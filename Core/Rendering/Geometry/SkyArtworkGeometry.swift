import Foundation
import simd

struct SkyArtworkVertex: Sendable {
    let direction: SIMD4<Float>
    let uv: SIMD2<Float>
}

/// Three published image-pixel anchors give exact directions at those stars.
/// Interpolate and extrapolate the affine surface over the full image, then
/// normalize each vertex onto the celestial sphere. No additional anchors are inferred.
struct SkyArtworkGeometry: Sendable {
    let id: ConstellationID
    let artwork: ConstellationArtwork
    let vertices: [SkyArtworkVertex]
    let center: SIMD3<Float>
    let radius: Float

    init?(item: ResolvedConstellation) {
        guard let artwork = item.definition.artwork, artwork.anchors.count == 3, item.artworkDirections.count == 3 else { return nil }
        guard Set(artwork.anchors.map(\.starID)).count == 3,
              artwork.anchors.allSatisfy({ anchor in
                  anchor.starID.hasPrefix("HIP ") && (Int(anchor.starID.dropFirst(4)) ?? 0) > 0 &&
                  (0...1).contains(anchor.u) && (0...1).contains(anchor.v)
              }) else { return nil }
        let uv = artwork.anchors.map { SIMD2(Float($0.u),Float($0.v)) }
        let directions = item.artworkDirections
        let u = uv[1]-uv[0], v = uv[2]-uv[0]
        let determinant = u.x*v.y-u.y*v.x
        guard abs(determinant) > 0.00001,
              abs(simd_dot(directions[0], simd_cross(directions[1], directions[2]))) > 1e-8 else { return nil }
        func vertex(_ point: SIMD2<Float>) -> SkyArtworkVertex? {
            if let index = uv.firstIndex(of: point) {
                return SkyArtworkVertex(direction: SIMD4(directions[index], 0), uv: point)
            }
            let d = point-uv[0]
            let b = (d.x*v.y-d.y*v.x)/determinant, c = (u.x*d.y-u.y*d.x)/determinant
            let raw = (1-b-c)*directions[0]+b*directions[1]+c*directions[2]
            guard simd_length(raw) > 0.00001 else { return nil }
            let direction = simd_normalize(raw)
            return SkyArtworkVertex(direction: SIMD4(direction.x,direction.y,direction.z,0),uv:point)
        }
        let subdivisions = 12
        // Include each anchor as a vertex, even between regular grid lines.
        let grid = (0...subdivisions).map { Float($0) / Float(subdivisions) }
        let xs = Set(grid + uv.map(\.x)).sorted()
        let ys = Set(grid + uv.map(\.y)).sorted()
        var vertices: [SkyArtworkVertex] = []
        for y in 1..<ys.count {
            for x in 1..<xs.count {
                let left = xs[x-1], right = xs[x]
                let top = ys[y-1], bottom = ys[y]
                guard let a = vertex(SIMD2(left,top)), let b = vertex(SIMD2(right,top)),
                      let c = vertex(SIMD2(left,bottom)), let d = vertex(SIMD2(right,bottom)) else { continue }
                vertices += [a,b,c,b,d,c]
            }
        }
        guard !vertices.isEmpty, let middle = vertex(SIMD2(0.5,0.5)) else { return nil }
        let center = SIMD3(middle.direction.x,middle.direction.y,middle.direction.z)
        self.center = center
        radius = vertices.reduce(Float(0)) { max($0,acos(max(-1,min(1,simd_dot(center,SIMD3($1.direction.x,$1.direction.y,$1.direction.z)))))) }
        id = item.definition.id; self.artwork = artwork; self.vertices = vertices
    }

    func visible(camera: SkyCamera, transform: simd_float3x3, aspect: Float) -> Bool {
        let diagonal = atan(camera.tangentHalfFOV*sqrt(1+aspect*aspect))
        return simd_dot(camera.forward,transform*center) >= cos(min(.pi,diagonal+radius+0.03))
    }
}

/// Determines the single constellation artwork in focus at the camera center using
/// IAU B1875 boundaries, with angular hysteresis and a short stabilization dwell.
@MainActor
final class ConstellationArtworkFocus {
    private static let hysteresisCosine: Float = cos(1.5 * .pi / 180)
    private static let evaluationEpsilonCosine: Float = cos(0.1 * .pi / 180)
    private static let stabilizationInterval: CFTimeInterval = 0.08

    private(set) var focusedConstellationID: ConstellationID?
    private(set) var focusedArtworkOwnerID: ConstellationID?
    private(set) var activationAge: TimeInterval = 0
    private var lastCommittedDirection: SIMD3<Float>?
    private var lastEvaluatedDirection: SIMD3<Float>?
    private var lastEquatorialToWorld: simd_float3x3?
    private var candidateID: ConstellationID?
    private var candidateSince: CFTimeInterval = 0
    private var hasEvaluated = false
    private var lastShowsBelow = false

    var hasPendingStabilization: Bool { candidateID != nil }

    func reset() {
        focusedConstellationID = nil
        focusedArtworkOwnerID = nil
        activationAge = 0
        lastCommittedDirection = nil
        lastEvaluatedDirection = nil
        lastEquatorialToWorld = nil
        candidateID = nil
        hasEvaluated = false
    }

    /// Returns at most 1 artwork owner ID: the focused constellation's owner.
    func activeArtworkIDs(selectedID: ConstellationID?) -> [ConstellationID] {
        if let focused = focusedArtworkOwnerID { return [focused] }
        return []
    }

    /// Evaluates the camera center against IAU boundaries. Returns true when focus changes.
    func update(camera: SkyCamera, input: SkyRenderInput, membership: ConstellationMembership?, timestamp: CFTimeInterval) -> Bool {
        guard input.showsArtwork || input.cinematicEffects, let membership else {
            let changed = focusedConstellationID != nil || candidateID != nil
            reset()
            return changed
        }

        let worldChanged = lastEquatorialToWorld.map {
            $0.columns.0 != input.equatorialToWorld.columns.0 ||
            $0.columns.1 != input.equatorialToWorld.columns.1 ||
            $0.columns.2 != input.equatorialToWorld.columns.2
        } ?? true

        let geometric = camera.geometricDirection(camera.forward)
        guard simd_length_squared(geometric) > 0.000001 else { return false }
        let eqDir = simd_normalize(simd_transpose(input.equatorialToWorld) * geometric)

        let changedVisibility = lastShowsBelow != input.showsBelow
        lastShowsBelow = input.showsBelow
        if !input.showsBelow && geometric.y < 0 {
            candidateID = nil
            hasEvaluated = false
            return commit(nil, direction: eqDir)
        }
        if hasEvaluated, !worldChanged, !changedVisibility, candidateID == nil,
           let previous = lastEvaluatedDirection, simd_dot(previous, eqDir) >= Self.evaluationEpsilonCosine {
            return false
        }

        lastEvaluatedDirection = eqDir
        lastEquatorialToWorld = input.equatorialToWorld
        let detectedID = membership.constellation(forJ2000Direction: SIMD3<Double>(Double(eqDir.x), Double(eqDir.y), Double(eqDir.z)))

        // Initial commit or Time Travel / reference frame jump commits immediately.
        if !hasEvaluated || worldChanged || changedVisibility {
            hasEvaluated = true
            candidateID = nil
            return commit(detectedID, direction: eqDir)
        }

        if detectedID == focusedConstellationID {
            candidateID = nil
            return false
        }

        // Angular hysteresis: ignore boundary jitter within 1.5° of the committed direction.
        if let committed = lastCommittedDirection, simd_dot(committed, eqDir) > Self.hysteresisCosine {
            candidateID = nil
            return false
        }

        // Stabilization dwell: avoid flashing through narrow constellations during fast pans.
        if candidateID != detectedID {
            candidateID = detectedID
            candidateSince = timestamp
            return false
        }

        guard timestamp - candidateSince >= Self.stabilizationInterval else { return false }
        candidateID = nil
        return commit(detectedID, direction: eqDir, activationAge: Self.stabilizationInterval)
    }

    private func commit(_ id: ConstellationID?, direction: SIMD3<Float>, activationAge: TimeInterval = 0) -> Bool {
        let nextOwner = ConstellationArtwork.ownerID(for: id)
        let changed = focusedConstellationID != id || focusedArtworkOwnerID != nextOwner
        focusedConstellationID = id
        focusedArtworkOwnerID = nextOwner
        if changed { self.activationAge = activationAge }
        lastCommittedDirection = direction
        return changed
    }
}

/// Shared by the Metal encoder and the annotation surface so the focus title,
/// artwork and astronomical geometry use one animation sample.
struct CinematicFocusFrame: Equatable {
    var id: ConstellationID?
    var stars: Float = 0
    var lines: Float = 0
    var artwork: Float = 0
    var title: Float = 0
    var age: Float = 0
    var awakening: Float = 0
    var sparkleOpacity: Float = 0
    var animating = false
    var sparks = false
}

/// One focused constellation at a time. An outgoing focus releases its artwork
/// before a new focus becomes visible. Changing the requested focus during an
/// exit only replaces the pending target, so rapid pans never restart a fade.
struct CinematicFocusTransition {
    private var current: ConstellationID?
    private var desired: ConstellationID?
    private var started: TimeInterval = 0
    private var outgoing: CinematicFocusFrame?
    private var entryBase = CinematicFocusFrame()
    private var recovering = false
    private var desiredAge: TimeInterval = 0
    private static let duration: TimeInterval = 0.45
    private static let exitDuration: TimeInterval = 0.20
    private static let recoveryDuration: TimeInterval = 0.14

    mutating func update(target: ConstellationID?, time: TimeInterval, animated: Bool, activationAge: TimeInterval = 0) -> CinematicFocusFrame {
        if desired != target { desiredAge = activationAge }
        desired = target
        if !animated {
            current = target
            outgoing = nil
            let settled = CinematicFocusFrame(id: target, stars: 1, lines: 1, artwork: 1, title: 1, age: Float(Self.duration))
            entryBase = settled
            recovering = false
            started = time - Self.duration
            return target == nil ? CinematicFocusFrame() : settled
        }
        if let outgoing {
            let elapsed = max(0, time - started)
            let t = Float(elapsed / Self.exitDuration)
            if t < 1 {
                let remaining = 1 - Self.ease(t)
                let age = min(Float(Self.duration), outgoing.age + Float(elapsed))
                let particleOpacity = outgoing.sparkleOpacity * remaining
                let fading = CinematicFocusFrame(id: outgoing.id, stars: outgoing.stars * remaining,
                    lines: outgoing.lines * remaining, artwork: outgoing.artwork * remaining,
                    title: outgoing.title * remaining, age: age, awakening: outgoing.awakening * remaining,
                    sparkleOpacity: particleOpacity, animating: true, sparks: outgoing.sparks && age < Float(Self.duration))
                if desired == outgoing.id {
                    // Returning to the same focus reverses the fade from the
                    // exact current values. Do not emit a second awakening.
                    self.outgoing = nil
                    entryBase = fading
                    started = time
                    recovering = true
                    return fading
                }
                return fading
            }
            self.outgoing = nil
            current = nil
        }
        if current != desired {
            let preceding = sample(time: time)
            if current != nil && max(preceding.stars, max(preceding.lines, max(preceding.artwork, preceding.title))) > 0.001 {
                outgoing = preceding
                started = time
                var frame = preceding
                frame.animating = true
                return frame
            }
            current = desired
            started = time - desiredAge
            entryBase = CinematicFocusFrame()
            recovering = false
        }
        return sample(time: time)
    }

    private func sample(time: TimeInterval) -> CinematicFocusFrame {
        guard let current else { return CinematicFocusFrame() }
        let elapsed = max(0, time - started)
        if recovering {
            let progress = Self.ease(Float(elapsed / Self.recoveryDuration))
            func restore(_ value: Float) -> Float { value + (1 - value) * progress }
            let age = min(Float(Self.duration), entryBase.age + Float(elapsed))
            return CinematicFocusFrame(id: current, stars: restore(entryBase.stars), lines: restore(entryBase.lines),
                artwork: restore(entryBase.artwork), title: restore(entryBase.title), age: age,
                awakening: entryBase.awakening * (1 - progress), sparkleOpacity: entryBase.sparkleOpacity * (1 - progress),
                animating: progress < 1, sparks: entryBase.sparks && age < Float(Self.duration) && progress < 1)
        }
        let age = Float(min(Self.duration, elapsed))
        func stage(_ from: Float, _ to: Float, _ base: Float) -> Float {
            base + (1 - base) * Self.ease((age - from) / (to - from))
        }
        // One short pulse rises with the concurrent star/line activation and
        // decays to zero before the stable focus state.
        let awakening = Self.ease((age - 0.08) / 0.07) * (1 - Self.ease((age - 0.15) / 0.30))
        let sparks = age > 0.08 && age < Float(Self.duration)
        return CinematicFocusFrame(id: current, stars: stage(0.08, 0.25, entryBase.stars),
            lines: stage(0.08, 0.35, entryBase.lines), artwork: stage(0.10, 0.45, entryBase.artwork),
            title: stage(0.15, 0.45, entryBase.title), age: age, awakening: awakening,
            sparkleOpacity: sparks ? 1 : 0, animating: age < Float(Self.duration), sparks: sparks)
    }

    private static func ease(_ value: Float) -> Float {
        let t = min(1, max(0, value))
        let remaining = 1 - t
        return 1 - remaining * remaining * remaining
    }
}

/// Explicit lifecycle state for persistent constellation artwork instances.
enum ArtworkLifecycle: String, Sendable {
    case pendingTexture
    case fadingIn
    case visible
    case fadingOut
    case inactive
}

/// Active display state for a single rendered artwork instance (at most 3 total,
/// including outgoing fading instances). All instances are guaranteed texture-ready.
struct ArtworkDisplaySlot: Equatable, Sendable {
    let id: ConstellationID
    let textureKey: String
    let lifecycle: ArtworkLifecycle
    var isPrimary: Bool
    /// Single authoritative opacity multiplier [0, 1] — never multiplied by another fade.
    var opacityFactor: Float
    /// 1.0 for primary, subtle for secondary.
    var edgeStrength: Float
    var awakening: Float
    var selectionWeight: Float
    /// Smoothly interpolated draw order so overlapping role swaps never pop.
    var compositingOrder: Float
    var animating: Bool
}

/// Inline storage keeps the three-slot presentation snapshot allocation-free.
struct ArtworkDisplayList: RandomAccessCollection, Equatable, Sendable {
    private var firstSlot: ArtworkDisplaySlot?
    private var secondSlot: ArtworkDisplaySlot?
    private var thirdSlot: ArtworkDisplaySlot?
    let startIndex = 0
    private(set) var endIndex = 0

    subscript(index: Int) -> ArtworkDisplaySlot {
        precondition(indices.contains(index))
        switch index {
        case 0: if let firstSlot { return firstSlot }
        case 1: if let secondSlot { return secondSlot }
        default: if let thirdSlot { return thirdSlot }
        }
        preconditionFailure("Invalid artwork slot")
    }

    mutating func insert(_ slot: ArtworkDisplaySlot) {
        func precedes(_ a: ArtworkDisplaySlot, _ b: ArtworkDisplaySlot) -> Bool {
            if abs(a.compositingOrder - b.compositingOrder) > 0.001 {
                return a.compositingOrder < b.compositingOrder
            }
            return a.id < b.id
        }
        var next = slot
        if let firstSlot, precedes(next, firstSlot) {
            self.firstSlot = next
            next = firstSlot
        } else if firstSlot == nil {
            firstSlot = next
            endIndex = 1
            return
        }
        if let secondSlot, precedes(next, secondSlot) {
            self.secondSlot = next
            next = secondSlot
        } else if secondSlot == nil {
            secondSlot = next
            endIndex = 2
            return
        }
        thirdSlot = next
        endIndex = 3
    }
}

struct MultiArtworkSnapshot: Equatable, Sendable {
    /// At most 3 ready-to-render slots in stable compositing order.
    let displaySlots: ArtworkDisplayList
    /// Prioritized IDs to keep loaded/pinned (primary first, then active/queued secondaries).
    let requestedIDs: [ConstellationID]
    let isAnimating: Bool
    let hasPendingCandidates: Bool
}

/// Priority-based multi-constellation artwork controller with persistent instance
/// lifecycle keyed by constellation ID, separate FOV and membership hysteresis,
/// texture readiness gating, and smooth reversal/role transitions.
@MainActor
final class MultiArtworkController {
    static let maxArtworks = 3
    static let secondaryOpacityFactor: Float = 0.42
    static let secondaryEdgeStrength: Float = 0.25

    private static let primaryRevealDuration: TimeInterval = 1.2
    private static let secondaryFadeDuration: TimeInterval = 0.8
    private static let fadeOutDuration: TimeInterval = 0.65
    private static let roleDuration: TimeInterval = 0.9
    nonisolated private static let awakeningDuration: TimeInterval = 1.0
    private static let minResidenceDuration: TimeInterval = 1.00
    private static let candidateStabilityDuration: TimeInterval = 0.25
    private static let exitGraceDuration: TimeInterval = 0.35
    private static let enterCoverageThreshold: Float = 0.14
    private static let exitCoverageThreshold: Float = 0.09
    private static let replacementScoreMargin: Float = 1.15
    private static let evaluationAngleCosine: Float = cos(0.5 * .pi / 180)
    private static let evaluationFOVThreshold: Float = 0.5

    private struct SlotState {
        let id: ConstellationID
        let textureKey: String
        let admittedAt: TimeInterval
        var lastSeenVisibleAt: TimeInterval
        var lifecycle: ArtworkLifecycle = .fadingIn
        var targetPrimary: Bool
        // Opacity, edge strength, compositing order and selected brightness.
        var current = SIMD4<Float>.zero
        var start = SIMD4<Float>.zero
        var target = SIMD4<Float>.zero
        var velocity = SIMD4<Float>.zero
        var initialSlope = SIMD4<Float>.zero
        var transitionStart: TimeInterval = 0
        var duration: TimeInterval = 0
        var awakeningStart: TimeInterval?
        var awakening: Float = 0
        var animating = false

        private func smootherstep(_ t: Float) -> Float {
            t * t * t * (10 + t * (6 * t - 15))
        }

        mutating func retarget(_ value: SIMD4<Float>, duration: TimeInterval, time: TimeInterval) {
            start = current
            target = value
            transitionStart = time
            self.duration = duration
            // Carry the presentation velocity through a retarget. Bound the
            // tangent to prevent overshoot, including on a mid-fade reversal.
            for i in 0..<4 {
                let delta = value[i] - start[i]
                let slope = velocity[i] * Float(duration)
                let room = slope > 0 ? 1 - start[i] : start[i] - (i == 2 ? -0.25 : 0)
                let limit = slope * delta >= 0 ? 2.5 * abs(delta) : 3 * room
                initialSlope[i] = min(limit, max(-limit, slope))
            }
            animating = true
        }

        mutating func advance(time: TimeInterval, animated: Bool) {
            let t = animated && duration > 0 ? Float(min(1, max(0, (time - transitionStart) / duration))) : 1
            if t < 1 {
                let remaining = 1 - t
                let delta = target - start
                // Quintic Hermite correction has zero endpoint acceleration
                // and reaches the target with zero velocity.
                let tangent = t * remaining * remaining * remaining * (1 + 3 * t)
                current = start + delta * smootherstep(t) + initialSlope * tangent
                let derivative = 30 * t * t * delta + (1 + 2 * t - 15 * t * t) * initialSlope
                velocity = derivative * (remaining * remaining / Float(duration))
            } else {
                current = target
                velocity = .zero
                lifecycle = target.x > 0 ? .visible : .inactive
            }
            if let began = awakeningStart, animated {
                let phase = Float(max(0, time - began) / MultiArtworkController.awakeningDuration)
                if phase < 1 {
                    let envelope = phase < 0.45 ? phase / 0.45 : (1 - phase) / 0.55
                    awakening = smootherstep(envelope)
                } else {
                    awakeningStart = nil
                    awakening = 0
                }
            } else {
                awakeningStart = nil
                awakening = 0
            }
            animating = t < 1 || awakeningStart != nil
        }
    }

    private struct PendingCandidate {
        let id: ConstellationID
        var firstSeenAt: TimeInterval
        var score: Float
    }

    private var slots: [ConstellationID: SlotState] = [:]
    private var slotIDs: [ConstellationID] = []
    private var requests: [ConstellationID] = []
    private var nextEvaluation: TimeInterval?
    private var scores: [ConstellationID: (score: Float, coverage: Float)] = [:]
    private var stableCandidates: [PendingCandidate] = []
    private var keptSecondaries: [ConstellationID] = []
    private var candidates: [ConstellationID: PendingCandidate] = [:]
    private var previousCandidates: [ConstellationID: PendingCandidate] = [:]
    private var desiredSecondaries: [ConstellationID] = []
    private var maxAllowed = 2
    private var lastCameraForward: SIMD3<Float>?
    private var lastFOV: Float?
    private var lastAspect: Float?
    private var lastSelectedID: ConstellationID?
    private var lastShowsBelow = false
    private var lastPrimaryID: ConstellationID?
    private var lastCatalogID: UUID?
    private var lastEquatorialToWorld: simd_float3x3?


    var isAnimating: Bool { slots.values.contains(where: \.animating) }

    func reset() {
        slots.removeAll(keepingCapacity: true)
        slotIDs.removeAll(keepingCapacity: true)
        requests.removeAll()
        nextEvaluation = nil
        candidates.removeAll(keepingCapacity: true)
        previousCandidates.removeAll(keepingCapacity: true)
        desiredSecondaries.removeAll(keepingCapacity: true)
        lastCameraForward = nil
        lastFOV = nil
        lastAspect = nil
        lastSelectedID = nil
        lastPrimaryID = nil
        lastCatalogID = nil
        lastEquatorialToWorld = nil

    }

    /// Adaptive FOV cap with ±2° hysteresis around 45° and 20° thresholds.
    private func updateMaxAllowed(fov: Float) -> Int {
        switch maxAllowed {
        case 3:
            if fov < 18 { maxAllowed = 1 }
            else if fov < 43 { maxAllowed = 2 }
        case 2:
            if fov >= 45 { maxAllowed = 3 }
            else if fov < 18 { maxAllowed = 1 }
        default:
            if fov >= 45 { maxAllowed = 3 }
            else if fov >= 20 { maxAllowed = 2 }
        }
        return maxAllowed
    }

    private func scheduleEvaluation(at deadline: TimeInterval) {
        nextEvaluation = min(nextEvaluation ?? deadline, deadline)
    }

    /// Reconciles membership and advances transitions on one monotonic clock.
    /// Guarantees: at most 3 rendered slots, never renders unready textures,
    /// never recreates existing slots, never resets opacity on role change.
    func update(
        camera: SkyCamera,
        input: SkyRenderInput,
        primaryOwnerID: ConstellationID?,
        aspect: Float,
        time: TimeInterval,
        animated: Bool,
        readyTextureKey: (ConstellationID) -> String?
    ) -> MultiArtworkSnapshot {
        guard input.showsArtwork, let catalog = input.catalog, aspect.isFinite, aspect > 0 else {
            reset()
            return MultiArtworkSnapshot(displaySlots: ArtworkDisplayList(), requestedIDs: [], isAnimating: false, hasPendingCandidates: false)
        }

        if lastCatalogID != catalog.identity {
            reset()
            lastCatalogID = catalog.identity
        }

        let fov = camera.verticalFieldOfViewDegrees
        let cap = updateMaxAllowed(fov: fov)

        // Explicit user selection bypasses automatic delays when visible.
        let explicitOwner = ConstellationArtwork.ownerID(for: input.selectedConstellationID)
        let explicitVisible: Bool = {
            guard let explicitOwner,
                  let mesh = catalog.artworkMeshes.first(where: { $0.id == explicitOwner }) else { return false }
            guard input.showsBelow || (input.equatorialToWorld * mesh.center).y >= -sin(min(mesh.radius, .pi / 2)) else { return false }
            return mesh.visible(camera: camera, transform: input.equatorialToWorld, aspect: aspect)
        }()
        let resolvedPrimary: ConstellationID? = explicitVisible ? explicitOwner :
            (input.showsBelow || camera.forward.y >= 0 ? primaryOwnerID : nil)
        let bypassDelays = explicitVisible && explicitOwner == resolvedPrimary

        let worldChanged = lastEquatorialToWorld.map {
            $0.columns.0 != input.equatorialToWorld.columns.0 ||
            $0.columns.1 != input.equatorialToWorld.columns.1 ||
            $0.columns.2 != input.equatorialToWorld.columns.2
        } ?? true

        let needsReselect = worldChanged
            || lastShowsBelow != input.showsBelow
            || lastSelectedID != explicitOwner
            || lastPrimaryID != resolvedPrimary
            || lastAspect.map { abs($0 - aspect) > 0.02 } ?? true
            || lastFOV.map { abs($0 - fov) > Self.evaluationFOVThreshold } ?? true
            || lastCameraForward.map { simd_dot($0, camera.forward) < Self.evaluationAngleCosine } ?? true
            || nextEvaluation.map { time >= $0 } == true

        var membershipChanged = lastPrimaryID != resolvedPrimary
        // Score visible meshes once when reevaluation is needed.
        if needsReselect {
            nextEvaluation = nil
            scores.removeAll(keepingCapacity: true)
            lastCameraForward = camera.forward
            lastFOV = fov
            lastAspect = aspect
            lastSelectedID = explicitOwner
            lastShowsBelow = input.showsBelow
            lastPrimaryID = resolvedPrimary
            lastEquatorialToWorld = input.equatorialToWorld

            let diagHalf = atan(camera.tangentHalfFOV * sqrt(1 + aspect * aspect))
            let cosDiag = cos(diagHalf)
            for mesh in catalog.artworkMeshes {
                let worldCenter = input.equatorialToWorld * mesh.center
                guard input.showsBelow || worldCenter.y >= -sin(min(mesh.radius, .pi / 2)) else { continue }
                let dot = simd_dot(camera.forward, worldCenter)
                let visible = dot >= cos(min(.pi, diagHalf + mesh.radius + 0.03))
                guard visible else { continue }
                let coverage = min(mesh.radius, diagHalf) / max(diagHalf, 0.001)
                let centerScore = max(0, (dot - cosDiag) / max(1 - cosDiag, 0.001))
                let score = coverage * 0.55 + centerScore * 0.45
                scores[mesh.id] = (score, coverage)
            }

            // Reconcile desired secondaries with separate enter/exit thresholds,
            // minimum residence (1000ms), candidate stability (250ms), and 15% score margin.
            let secondaryLimit = max(0, cap - (resolvedPrimary == nil ? 0 : 1))
            keptSecondaries.removeAll(keepingCapacity: true)
            for id in desiredSecondaries where id != resolvedPrimary {
                if let info = scores[id], info.coverage >= Self.exitCoverageThreshold {
                    keptSecondaries.append(id)
                } else if let slot = slots[id], time - slot.lastSeenVisibleAt < Self.exitGraceDuration {
                    keptSecondaries.append(id)
                    scheduleEvaluation(at: slot.lastSeenVisibleAt + Self.exitGraceDuration)
                }
            }
            // Trim excess if FOV cap shrank, retiring the lowest-scoring / oldest non-primary first.
            while keptSecondaries.count > secondaryLimit {
                let dropIdx = keptSecondaries.enumerated().min { a, b in
                    let sa = scores[a.element]?.score ?? 0
                    let sb = scores[b.element]?.score ?? 0
                    if abs(sa - sb) > 0.0001 { return sa < sb }
                    return a.element > b.element
                }?.offset ?? keptSecondaries.count - 1
                let dropped = keptSecondaries.remove(at: dropIdx)
                SkyRenderMetrics.artworkEvent("secondary_trimmed_fov", id: dropped)
            }

            // Gather eligible new candidates above enter threshold (0.14).
            stableCandidates.removeAll(keepingCapacity: true)
            swap(&previousCandidates, &candidates)
            candidates.removeAll(keepingCapacity: true)
            for (id, info) in scores where id != resolvedPrimary && !keptSecondaries.contains(id) && info.coverage >= Self.enterCoverageThreshold {
                let firstSeen = previousCandidates[id]?.firstSeenAt ?? time
                let candidate = PendingCandidate(id: id, firstSeenAt: firstSeen, score: info.score)
                candidates[id] = candidate
                let eligible = firstSeen + Self.candidateStabilityDuration
                if time >= eligible {
                    stableCandidates.append(candidate)
                } else if secondaryLimit > 0 {
                    scheduleEvaluation(at: eligible)
                }
            }
            stableCandidates.sort { lhs, rhs in
                if abs(lhs.score - rhs.score) > 0.0001 { return lhs.score > rhs.score }
                return lhs.id < rhs.id
            }

            for candidate in stableCandidates {
                if keptSecondaries.count < secondaryLimit {
                    keptSecondaries.append(candidate.id)
                    candidates.removeValue(forKey: candidate.id)
                } else if secondaryLimit > 0 {
                    // Only replace a resident secondary after minimum residence AND with >= 15% score margin.
                    guard let weakest = keptSecondaries.enumerated().min(by: { a, b in
                        let sa = scores[a.element]?.score ?? 0
                        let sb = scores[b.element]?.score ?? 0
                        if abs(sa - sb) > 0.0001 { return sa < sb }
                        return a.element > b.element
                    }) else { break }
                    let residentID = weakest.element
                    let residentScore = scores[residentID]?.score ?? 0
                    let residentAge = slots[residentID].map { time - $0.admittedAt } ?? Self.minResidenceDuration
                    guard candidate.score > residentScore * Self.replacementScoreMargin else { continue }
                    if residentAge < Self.minResidenceDuration {
                        scheduleEvaluation(at: time + Self.minResidenceDuration - residentAge)
                    } else {
                        keptSecondaries[weakest.offset] = candidate.id
                        candidates.removeValue(forKey: candidate.id)
                        SkyRenderMetrics.artworkEvent("slot_replacement_queued", id: candidate.id, detail: "replaces=\(residentID)")
                    }
                }
            }
            membershipChanged = membershipChanged || desiredSecondaries != keptSecondaries
            swap(&desiredSecondaries, &keptSecondaries)
            // Once displaced, a visible slot has a fixed grace deadline.
            for id in slotIDs {
                if id == resolvedPrimary && scores[id] != nil ||
                    desiredSecondaries.contains(id) && (scores[id]?.coverage ?? 0) >= Self.exitCoverageThreshold {
                    slots[id]?.lastSeenVisibleAt = time
                }
            }
        }

        // Sample existing instances before changing targets, including when
        // the display link skipped a frame or Reduce Motion was toggled.
        for id in slotIDs {
            guard var slot = slots[id] else { continue }
            slot.advance(time: time, animated: animated)
            if slot.lifecycle == .inactive {
                slots.removeValue(forKey: id)
                membershipChanged = true
                SkyRenderMetrics.artworkEvent("slot_retired", id: id)
            } else {
                slots[id] = slot
            }
        }
        if membershipChanged {
            slotIDs.removeAll { slots[$0] == nil }
            requests = []
            if let resolvedPrimary { requests.append(resolvedPrimary) }
            requests.append(contentsOf: desiredSecondaries)
            for id in slotIDs where !requests.contains(id) { requests.append(id) }
        }

        let targetCount = desiredSecondaries.count + (resolvedPrimary == nil ? 0 : 1)
        let replacementReady = requests.prefix(targetCount).contains { slots[$0] == nil && readyTextureKey($0) != nil }
        for id in slotIDs {
            guard var slot = slots[id] else { continue }
            let primary = id == resolvedPrimary
            let wanted = primary || desiredSecondaries.contains(id)
            if !wanted {
                guard slot.lifecycle != .fadingOut else { continue }
                let deadline = slot.lastSeenVisibleAt + Self.exitGraceDuration
                if !replacementReady && !bypassDelays && time < deadline {
                    scheduleEvaluation(at: deadline)
                    continue
                }
                slot.lifecycle = .fadingOut
                slot.retarget(SIMD4(0, 0, -0.25, 0), duration: Self.fadeOutDuration, time: time)
                SkyRenderMetrics.artworkEvent("transition_fade_out", id: id)
            } else {
                let value = target(primary: primary, selected: id == explicitOwner)
                guard slot.target != value || slot.lifecycle == .fadingOut else { continue }
                let reversing = slot.lifecycle == .fadingOut
                if primary && !slot.targetPrimary && !reversing && animated && slot.awakeningStart == nil {
                    slot.awakeningStart = time
                }
                slot.targetPrimary = primary
                slot.lifecycle = slot.current.x < value.x ? .fadingIn : .visible
                let duration = reversing ? (primary ? Self.primaryRevealDuration : Self.secondaryFadeDuration) : Self.roleDuration
                slot.retarget(value, duration: duration, time: time)
                SkyRenderMetrics.artworkEvent(reversing ? "transition_reversed" : "role_changed", id: id)
            }
            slot.advance(time: time, animated: animated)
            slots[id] = slot
        }

        // An immediate transition releases its slot in this frame. Animated
        // replacements wait at most the outgoing fade, except explicit picks.
        if !animated {
            slotIDs.removeAll { id in
                guard slots[id]?.lifecycle == .inactive else { return false }
                slots.removeValue(forKey: id)
                return true
            }
        }
        for id in requests.prefix(targetCount) where slots[id] == nil {
            guard let key = readyTextureKey(id) else { continue }
            let primary = id == resolvedPrimary
            if slots.count >= Self.maxArtworks {
                guard bypassDelays, primary, let victim = slots.values
                    .lazy.filter({ $0.lifecycle == .fadingOut })
                    .min(by: { $0.current.x < $1.current.x }) else { continue }
                slots.removeValue(forKey: victim.id)
                slotIDs.removeAll { $0 == victim.id }
                SkyRenderMetrics.artworkEvent("slot_preempted", id: victim.id)
            }
            let value = target(primary: primary, selected: id == explicitOwner)
            var slot = SlotState(id: id, textureKey: key, admittedAt: time, lastSeenVisibleAt: time, targetPrimary: primary)
            slot.current.z = value.z
            slot.current.w = value.w
            if primary && animated { slot.awakeningStart = time }
            slot.retarget(value, duration: primary ? Self.primaryRevealDuration : Self.secondaryFadeDuration, time: time)
            slot.advance(time: time, animated: animated)
            slots[id] = slot
            slotIDs.append(id)
            SkyRenderMetrics.artworkEvent("slot_admitted", id: id)
        }
        if requests.dropFirst(targetCount).contains(where: { slots[$0] == nil }) {
            requests.removeAll { id in id != resolvedPrimary && !desiredSecondaries.contains(id) && slots[id] == nil }
        }

        var display = ArtworkDisplayList()
        for id in slotIDs {
            guard let slot = slots[id] else { continue }
            display.insert(ArtworkDisplaySlot(
                id: id, textureKey: slot.textureKey, lifecycle: slot.lifecycle, isPrimary: slot.targetPrimary,
                opacityFactor: slot.current.x, edgeStrength: slot.current.y,
                awakening: slot.awakening, selectionWeight: slot.current.w,
                compositingOrder: slot.current.z, animating: slot.animating
            ))
        }
        // Texture completion requests its own frame. Only timed membership
        // decisions need to keep the scheduler awake between callbacks.
        return MultiArtworkSnapshot(displaySlots: display, requestedIDs: requests,
                                    isAnimating: isAnimating, hasPendingCandidates: nextEvaluation != nil)
    }

    private func target(primary: Bool, selected: Bool) -> SIMD4<Float> {
        SIMD4(primary ? 1 : Self.secondaryOpacityFactor, primary ? 1 : Self.secondaryEdgeStrength,
              primary ? 1 : 0, selected ? 1 : 0)
    }
}
