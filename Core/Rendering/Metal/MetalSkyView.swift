import SwiftUI
import MetalKit
import QuartzCore
import simd
import AstronomyEngine

struct MetalSkyView: UIViewRepresentable {
    let input: SkyRenderInput
    let session: SkyCameraSession
    let tracking: SkyTrackingController
    let active: Bool
    let playbackActive: Bool
    let onPlaybackFrame: () -> Void
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    var onMeasurement: (Double?) -> Void = { _ in }
    var onManualPan: () -> Void = {}
    var onDynamicSelection: () -> Void = {}
    var onMeteorSelection: (ObservationTarget) -> Void = { _ in }
    let onSelection: (String?) -> Void
    let onConstellationSelection: (ConstellationID) -> Void
    var onDeepSkySelection: (DeepSkyObject) -> Void = { _ in }
    let onSolarSelection: (SolarSystemBody) -> Void

    func makeUIView(context: Context) -> SkyCanvasView { SkyCanvasView(session: session, tracking: tracking) }
    func updateUIView(_ view: SkyCanvasView, context: Context) {
        view.onPlaybackFrame = onPlaybackFrame
        view.setPlaybackActive(playbackActive)
        view.onSelection = onSelection
        view.onMeasurement = onMeasurement
        view.onManualPan = onManualPan
        view.onDynamicSelection = onDynamicSelection
        view.onMeteorSelection = onMeteorSelection
        view.onConstellationSelection = onConstellationSelection
        view.onSolarSelection = onSolarSelection
        view.onDeepSkySelection = onDeepSkySelection
        view.update(input, active: active, reduceMotion: reduceMotion)
    }
    static func dismantleUIView(_ view: SkyCanvasView, coordinator: ()) { view.stop() }
}

/// RunLoop owns the display link and its target; the target must never retain the canvas.
@MainActor
private final class SkyFrameTarget: NSObject {
    weak var owner: SkyCanvasView?
    init(owner: SkyCanvasView) { self.owner = owner }
    @objc func tick(_ link: CADisplayLink) {
        if let owner { owner.displayFrame(link) } else { link.invalidate() }
    }
}

@MainActor
final class SkyCanvasView: UIView, UIGestureRecognizerDelegate {
    private struct CameraAnimation {
        let start: SkyCamera
        let end: SkyCamera
        let began: CFTimeInterval
    }

    private let metalView = MTKView()
    private let annotations: SkyAnnotationsView
    private var renderer: MetalSkyRenderer?
    private let session: SkyCameraSession
    private let tracking: SkyTrackingController
    private let artworkFocus = ConstellationArtworkFocus()
    private let multiArtwork = MultiArtworkController()
    private var lastArtworkIDs: [ConstellationID] = []
    private var lastArtworkUsedFallback = false
    private var focusTransition = CinematicFocusTransition()
    private var focusFrame = CinematicFocusFrame()
    private var cinematicClock: TimeInterval = 0
    private var lastArtworkCatalogID: UUID?
    private var lastArtworkSlots = ArtworkDisplayList()
    private var artworkHasPending = false
    private let frameConsumerID = UUID()
    private var input = SkyRenderInput()
    private var hasInput = false
    private var displayLink: CADisplayLink?
    private var active = false
    private var playbackActive = false
    var onPlaybackFrame: (() -> Void)?
    private var attached = false
    private var stopped = false
    private var reduceMotion = false
    private var dirty = true
    private var lastTick: CFTimeInterval?
    private var lastSubmittedFrameTimestamp: CFTimeInterval?
    private var lastVisualSubmission: CFTimeInterval?
    private var lastCamera: SkyCamera?
    private var inertia = SIMD2<Float>.zero // radians per second
    private var animation: CameraAnimation?
    private var panTouches = 0
    private var pinching = false
    private var trackingPanDistance: CGFloat = 0
    private var panWasPinching = false
    private var panActive = false
    private var lastViewport = CGSize.zero
    var onSelection: ((String?) -> Void)?
    var onMeasurement: ((Double?) -> Void)?
    var onManualPan: (() -> Void)?
    var onDynamicSelection: (() -> Void)?
    var onMeteorSelection: ((ObservationTarget) -> Void)?
    private var measurementStart: SIMD3<Float>?
    var onConstellationSelection: ((ConstellationID) -> Void)?
    var onSolarSelection: ((SolarSystemBody) -> Void)?
    var onDeepSkySelection: ((DeepSkyObject) -> Void)?
    private var canRender: Bool { active && attached && !stopped }

    init(session: SkyCameraSession, tracking: SkyTrackingController) {
        self.session = session
        self.tracking = tracking
        annotations = SkyAnnotationsView(frame: .zero, imageCache: session.resources.artworkImages)
        super.init(frame: .zero)
        metalView.device = session.resources.device
        metalView.colorPixelFormat = .bgra8Unorm_srgb
        isOpaque = false; metalView.isOpaque = false
        metalView.clearColor = MTLClearColorMake(0, 0, 0, 0)
        // The display link explicitly calls MTKView.draw(). MTKView never schedules another frame loop.
        metalView.isPaused = true
        metalView.enableSetNeedsDisplay = false
        addSubview(metalView)
        addSubview(annotations)
        annotations.onInvalidated = { [weak self] in self?.requestFrame() }
        do {
            renderer = try MetalSkyRenderer(view: metalView, session: session)
            renderer?.onViewportChanged = { [weak self] in self?.requestFrame() }
            renderer?.onFailure = { [weak self] error in self?.fallback(reason: error) }
            SkyMetalDiagnostics.logger.notice("event=active_backend backend=metal initialization=success awaiting_gpu_completion=true")
        } catch { fallback(reason: error) }

        let pan = UIPanGestureRecognizer(target: self, action: #selector(pan(_:)))
        pan.minimumNumberOfTouches = 1
        pan.maximumNumberOfTouches = 2
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinch(_:)))
        let tap = UITapGestureRecognizer(target: self, action: #selector(tap(_:)))
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(doubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        tap.require(toFail: doubleTap)
        for recognizer in [tap, doubleTap] {
            recognizer.require(toFail: pan)
            recognizer.require(toFail: pinch)
        }
        for gesture in [pan, pinch, tap, doubleTap] { gesture.delegate = self; addGestureRecognizer(gesture) }
    }

    required init?(coder: NSCoder) { nil }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        synchronizeVisibility()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        metalView.frame = bounds
        annotations.frame = bounds
        if let orientation = window?.windowScene?.interfaceOrientation { tracking.setInterfaceOrientation(orientation) }
        if lastViewport != bounds.size {
            lastViewport = bounds.size
            requestFrame()
        }
    }

    private func fallback(reason: any Error) {
        SkyMetalDiagnostics.failure("fallback", reason)
        SkyMetalDiagnostics.logger.error("event=active_backend backend=core_graphics reason=\(SkyMetalDiagnostics.describe(reason), privacy: .public)")
        metalView.delegate = nil
        renderer?.onFailure = nil
        renderer = nil
        metalView.isHidden = true
        annotations.drawsStars = true
        annotations.rendersSolarDiscs = false
        annotations.rendersDeepSkyMarkers = false
        // Re-request the same focused artwork as a CPU image even if its focus
        // and catalog did not change during the backend transition.
        session.resources.cancelArtworkLoads()
        lastArtworkIDs = []
        lastArtworkUsedFallback = false
        lastArtworkCatalogID = nil
        requestFrame()
    }

    func update(_ newInput: SkyRenderInput, active: Bool, reduceMotion: Bool) {
        let changed = !hasInput || !input.hasSameRenderState(as: newInput)
        let lifecycleChanged = self.active != active
        let motionChanged = self.reduceMotion != reduceMotion
        guard changed || lifecycleChanged || motionChanged else { return }
        if input.measuring != newInput.measuring { measurementStart = nil }
        let wasSolar = input.selectedSolarBody != nil
        let oldProfile = input.opticalProfile
        input = newInput
        hasInput = true
        self.active = active
        self.reduceMotion = reduceMotion
        session.camera.appliesRefraction = input.refraction
        if wasSolar != (input.selectedSolarBody != nil) || oldProfile != input.opticalProfile {
            session.camera.setSolarMagnification(input.selectedSolarBody != nil || input.opticalProfile != nil)
        }
        if session.resetID != input.zoomReset { session.resetID = input.zoomReset; resetOpticalZoom() }
        if oldProfile != input.opticalProfile {
            session.camera.flipHorizontal = input.opticalProfile?.flipHorizontal ?? false
            session.camera.flipVertical = input.opticalProfile?.flipVertical ?? false
            resetOpticalZoom()
            cancelCameraMotion()
        }
        if let orientation = window?.windowScene?.interfaceOrientation { tracking.setInterfaceOrientation(orientation) }
        if reduceMotion, let animation { session.camera = animation.end; cancelCameraMotion() }
        if input.cameraMode {
            session.camera.flipHorizontal = false; session.camera.flipVertical = false
            if let fov = input.cameraFOV { session.camera.setFieldOfView(fov) }
            cancelCameraMotion()
        }
        if lifecycleChanged { synchronizeVisibility() }
        else {
            renderer?.update(input, active: canRender, reduceMotion: reduceMotion)
            if canRender { applyPendingFocus(); requestFrame() }
        }
    }

    private func synchronizeVisibility() {
        let shouldAttach = active && window != nil && !stopped
        if attached != shouldAttach {
            attached = shouldAttach
            if attached {
                tracking.attachFrameConsumer(id: frameConsumerID) { [weak self] in self?.trackingChanged() }
            } else {
                tracking.detachFrameConsumer(id: frameConsumerID)
                cancelCameraMotion()
                displayLink?.invalidate(); displayLink = nil
                lastTick = nil
            }
        }
        renderer?.update(input, active: canRender, reduceMotion: reduceMotion)
        if canRender {
            applyPendingFocus()
            requestFrame()
        }
    }

    private func resetOpticalZoom() {
        if let profile = input.opticalProfile, bounds.height > 0 {
            let tangent = tan(Float(profile.trueFOV) * Float.pi / 360)
                / min(1, Float(bounds.width / bounds.height))

            session.camera.setFieldOfView(
                2 * atan(tangent * 1.2) * 180 / Float.pi
            )
        } else {
            session.camera.resetZoom()
        }
    }

    private func applyPendingFocus() {
        guard let focus = input.focus, focus.identity != session.focusID else { return }
        session.focusID = focus.identity
        guard !session.isTracking else { return }
        var target = session.camera
        target.look(at: focus.direction)
        if input.opticalProfile == nil, let radius = focus.angularRadiusDegrees, bounds.height > 0 { target.fit(angularRadiusDegrees: radius, aspect: Float(bounds.width/bounds.height)) }
        animate(to: target, enabled: focus.animated)
    }

    private func animate(to target: SkyCamera, enabled: Bool = true) {
        cancelCameraMotion()
        if enabled && !reduceMotion { animation = CameraAnimation(start: session.camera, end: target, began: CACurrentMediaTime()) }
        else { session.camera = target }
        requestFrame()
    }

    private func trackingChanged() {
        if session.isTracking { cancelCameraMotion() }
        requestFrame()
    }

    func stop() {
        stopped = true
        session.resources.cancelArtworkLoads()
        artworkFocus.reset()
        multiArtwork.reset()
        lastArtworkIDs = []
        synchronizeVisibility()
        displayLink?.invalidate(); displayLink = nil
        cancelCameraMotion()
        metalView.delegate = nil
        renderer?.onViewportChanged = nil
        renderer?.onFailure = nil
        annotations.onInvalidated = nil
        onSelection = nil; onConstellationSelection = nil; onSolarSelection = nil; onPlaybackFrame = nil
        onDeepSkySelection = nil; onDynamicSelection = nil; onMeteorSelection = nil; onMeasurement = nil; onManualPan = nil
        renderer = nil
    }

    func setPlaybackActive(_ active: Bool) {
        guard playbackActive != active else { return }
        playbackActive = active
        if active { requestFrame() }
    }

    private func cancelCameraMotion() { animation = nil; inertia = .zero }

    private func requestFrame() {
        dirty = true
        guard canRender else { return }
        if displayLink == nil {
            let target = SkyFrameTarget(owner: self)
            let link = CADisplayLink(target: target, selector: #selector(SkyFrameTarget.tick(_:)))
            let maximum = Float(window?.screen.maximumFramesPerSecond ?? 60)
            link.preferredFrameRateRange = CAFrameRateRange(minimum: min(30,maximum), maximum: maximum, preferred: maximum)
            link.isPaused = true
            link.add(to: .main, forMode: .common)
            displayLink = link
        }
        if displayLink?.isPaused == true { lastTick = nil; lastSubmittedFrameTimestamp = nil; lastVisualSubmission = nil; displayLink?.isPaused = false }
    }

    fileprivate func displayFrame(_ link: CADisplayLink) {
        guard canRender else { link.isPaused = true; lastTick = nil; return }
        let timing = SkyRenderMetrics.begin()
        let now = CACurrentMediaTime()
        let interval = max(0, lastTick.map { now - $0 } ?? link.duration)
        let dt = Float(min(0.1, interval))
        lastTick = now
        cinematicClock += Double(dt)
        if playbackActive { onPlaybackFrame?() }
        tracking.consumeMotionFrame()
        if let animation {
            let t = min(1, max(0, Float(now - animation.began)/0.8))
            let eased = t*t*(3-2*t)
            session.camera.setOrientation(simd_slerp(animation.start.orientation,animation.end.orientation,eased))
            session.camera.setFieldOfView(animation.start.verticalFieldOfViewDegrees + (animation.end.verticalFieldOfViewDegrees-animation.start.verticalFieldOfViewDegrees)*eased)
            if t >= 1 { self.animation = nil }
        } else if simd_length(inertia) > 0.006 {
            session.camera.pan(horizontalRadians: inertia.x*dt, verticalRadians: inertia.y*dt)
            inertia *= exp(-9*dt)
        } else { inertia = .zero }

        let camera = session.camera
        let previousFocus = focusFrame
        let artworkChanged = updateArtworkFocus(camera: camera, timestamp: now)
        let focusChanged = previousFocus != focusFrame
        let twinkling = renderer != nil && input.catalog != nil && input.cinematicEffects && input.showsStars && !reduceMotion && !input.cameraMode
        let cameraChanged = lastCamera.map { $0.orientation.vector != camera.orientation.vector || $0.verticalFieldOfViewDegrees != camera.verticalFieldOfViewDegrees } ?? true
        let rendererChanged = renderer?.advanceFrame(timestamp: now) == true
        let annotationsChanged = dirty || artworkChanged || cameraChanged || rendererChanged || focusChanged
        // Poll motion at display rate; only the subtle twinkle-only redraws of
        // a stationary sky need a lower cadence. Interaction and focus changes
        // continue to submit every display frame.
        let twinkleDue = twinkling && (lastVisualSubmission.map { now - $0 >= 1.0 / 30.0 - 0.001 } ?? true)
        if annotationsChanged || twinkleDue, bounds.width > 0, bounds.height > 0 {
            dirty = false
            if let renderer {
                renderer.prepareFrame(camera: camera, focus: focusFrame, time: cinematicClock, twinkling: twinkling)
                metalView.draw()
                // A drawable can be transiently unavailable on attachment or resize.
                if !renderer.submittedFrame { dirty = true }
            }
            // Keep the last overlay when the drawable is unavailable. Both layers
            // will receive the next coherent snapshot when submission resumes.
            if renderer?.submittedFrame != false {
                if annotationsChanged {
                    annotations.rendersDeepSkyMarkers = renderer?.rendersDeepSkyMarkers == true
                    annotations.rendersSolarDiscs = renderer?.rendersSolarDiscs == true
                    annotations.update(input: input, camera: camera, tracking: session.isTracking,
                                       interpolateSolar: renderer != nil && !reduceMotion,
                                       solarSnapshot: renderer?.frameSolarObjects, timestamp: now, focus: focusFrame)
                }
                lastCamera = camera
                lastVisualSubmission = now
                if timing > 0 {
                    let submittedInterval = lastSubmittedFrameTimestamp.map { now - $0 } ?? interval
                    lastSubmittedFrameTimestamp = now
                    SkyRenderMetrics.frame(start: timing, interval: submittedInterval)
                }
            }
        }
        if bounds.width <= 0 || bounds.height <= 0 { dirty = false }
        if !dirty && animation == nil && inertia == .zero && !playbackActive && !tracking.requiresMotionFrames && !artworkFocus.hasPendingStabilization && !focusFrame.animating && !multiArtwork.isAnimating && !artworkHasPending && !twinkling && renderer?.needsAnimationFrame != true {
            link.isPaused = true; lastTick = nil
        }
    }

    /// Runs focus detection, adaptive multi-artwork selection, and async requests outside the Metal draw pass.
    private func updateArtworkFocus(camera: SkyCamera, timestamp: CFTimeInterval) -> Bool {
        guard input.showsArtwork || input.cinematicEffects else {
            focusFrame = focusTransition.update(target: nil, time: cinematicClock, animated: false)
            artworkHasPending = false
            if !lastArtworkIDs.isEmpty || !lastArtworkSlots.isEmpty || artworkFocus.focusedConstellationID != nil {
                artworkFocus.reset()
                multiArtwork.reset()
                lastArtworkIDs = []
                lastArtworkUsedFallback = false
                lastArtworkSlots = ArtworkDisplayList()
                lastArtworkCatalogID = nil
                renderer?.activeArtworks = ArtworkDisplayList()
                annotations.activeArtworks = ArtworkDisplayList()
                session.resources.cancelArtworkLoads()
                return true
            }
            return false
        }
        let focusChanged = artworkFocus.update(camera: camera, input: input, membership: session.constellationMembership, timestamp: timestamp)
        let animated = input.cinematicEffects && !reduceMotion && renderer != nil && !input.cameraMode
        focusFrame = focusTransition.update(target: artworkFocus.focusedConstellationID, time: cinematicClock, animated: animated, activationAge: artworkFocus.activationAge)
        let aspect = bounds.height > 0 ? Float(bounds.width / bounds.height) : 1
        let snapshot: MultiArtworkSnapshot
        if input.showsArtwork {
            let primaryOwner = ConstellationArtwork.ownerID(for: focusFrame.id) ?? artworkFocus.focusedArtworkOwnerID
            let activeRenderer = renderer
            let resources = session.resources
            let catalog = input.catalog
            snapshot = multiArtwork.update(
                camera: camera,
                input: input,
                primaryOwnerID: primaryOwner,
                aspect: aspect,
                time: cinematicClock,
                animated: animated,
                readyTextureKey: { id in
                    guard let mesh = catalog?.artworkMeshes.first(where: { $0.id == id }) else { return nil }
                    if activeRenderer != nil {
                        return resources.cachedTexture(for: mesh.artwork) == nil ? nil : mesh.artwork.textureKey
                    }
                    return resources.cachedImage(for: mesh.artwork) == nil ? nil : mesh.artwork.imageKey
                }
            )
        } else {
            multiArtwork.reset()
            snapshot = MultiArtworkSnapshot(displaySlots: ArtworkDisplayList(), requestedIDs: [], isAnimating: false, hasPendingCandidates: false)
        }
        artworkHasPending = snapshot.hasPendingCandidates
        let slots = snapshot.displaySlots
        let requestedIDs = snapshot.requestedIDs
        let catalogID = input.catalog?.identity
        let usingFallback = renderer == nil
        let slotsChanged = slots != lastArtworkSlots
        lastArtworkSlots = slots
        renderer?.activeArtworks = slots
        annotations.activeArtworks = usingFallback ? slots : ArtworkDisplayList()
        let requestChanged = requestedIDs != lastArtworkIDs || catalogID != lastArtworkCatalogID || usingFallback != lastArtworkUsedFallback
        if requestChanged {
            lastArtworkIDs = requestedIDs
            lastArtworkUsedFallback = usingFallback
            lastArtworkCatalogID = catalogID
            let prioritizedMeshes = requestedIDs.compactMap { id in input.catalog?.artworkMeshes.first(where: { $0.id == id }) }
            let gpuArtworks = renderer.map { r in prioritizedMeshes.filter { r.canLoadArtwork($0) }.map(\.artwork) } ?? []
            let cpuArtworks = renderer == nil ? prioritizedMeshes.map(\.artwork) : []
            session.resources.requestTextures(for: gpuArtworks) { [weak self] in self?.requestFrame() }
            session.resources.requestImages(for: cpuArtworks) { [weak self] in self?.requestFrame() }
        }
        return focusChanged || slotsChanged || requestChanged
    }

    func gestureRecognizer(_ first: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith second: UIGestureRecognizer) -> Bool {
        (first is UIPanGestureRecognizer && second is UIPinchGestureRecognizer) || (first is UIPinchGestureRecognizer && second is UIPanGestureRecognizer)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard canRender else { return false }
        if animation != nil || inertia != .zero { cancelCameraMotion(); requestFrame() }
        return true
    }

    @objc private func pan(_ g: UIPanGestureRecognizer) {
        guard !input.cameraMode, bounds.height > 0 else { return }
        switch g.state {
        case .began:
            onManualPan?()
            cancelCameraMotion()
            panActive = true; panTouches = g.numberOfTouches; trackingPanDistance = 0; panWasPinching = pinching || panTouches > 1
            g.setTranslation(.zero,in:self)
            if panTouches == 1, tracking.enabled { tracking.disable() }
        case .changed:
            let count = g.numberOfTouches
            if count != panTouches {
                // UIKit changes the translation origin when a finger joins or leaves. Rebase before applying deltas.
                panTouches = count; trackingPanDistance = 0; panWasPinching = panWasPinching || count > 1
                g.setTranslation(.zero,in:self)
                return
            }
            let delta = g.translation(in:self); g.setTranslation(.zero,in:self)
            if session.isTracking {
                trackingPanDistance += hypot(delta.x,delta.y)
                // A pinch alone must not exit tracking; deliberate centroid translation does.
                guard count == 1 || trackingPanDistance >= 6 else { return }
                tracking.disable()
            }
            let factor = session.camera.verticalFieldOfViewDegrees * .pi / 180 / Float(bounds.height)
            session.camera.pan(horizontalRadians:Float(delta.x)*factor*session.camera.projectionSigns.x,verticalRadians:Float(delta.y)*factor*session.camera.projectionSigns.y)
            requestFrame()
        case .ended:
            if !reduceMotion && !pinching && !panWasPinching && !session.isTracking {
                let factor = session.camera.verticalFieldOfViewDegrees * .pi / 180 / Float(bounds.height)
                let velocity = g.velocity(in:self)
                inertia = SIMD2(Float(velocity.x),Float(velocity.y))*factor
            }
            panActive = false; panTouches = 0; panWasPinching = false; requestFrame()
        case .cancelled, .failed:
            panActive = false; panTouches = 0; panWasPinching = false; inertia = .zero
        default: break
        }
    }

    @objc private func pinch(_ g: UIPinchGestureRecognizer) {
        guard !input.cameraMode, bounds.width > 0, bounds.height > 0 else { return }
        switch g.state {
        case .began:
            pinching = true; panWasPinching = true; cancelCameraMotion(); g.scale = 1
        case .changed:
            guard g.numberOfTouches == 2 else { g.scale = 1; return }
            let p = g.location(in:self)
            let ndc = SIMD2(Float(2*p.x/bounds.width-1),Float(1-2*p.y/bounds.height))
            if session.isTracking { session.camera.zoom(scale:Float(g.scale)) }
            else { session.camera.zoom(scale:Float(g.scale),around:ndc,aspect:Float(bounds.width/bounds.height)) }
            g.scale = 1; requestFrame()
        case .ended, .cancelled, .failed:
            pinching = false; g.scale = 1
        default: break
        }
    }

    @objc private func doubleTap(_ g: UITapGestureRecognizer) {
        guard !input.cameraMode, g.state == .ended, !panActive, !pinching, bounds.width > 0, bounds.height > 0 else { return }
        cancelCameraMotion()
        if session.isTracking { session.camera.zoom(scale:2); requestFrame(); return }
        let p = g.location(in:self)
        let direction = session.camera.ray(normalizedPoint: SIMD2(Float(2*p.x/bounds.width-1),Float(1-2*p.y/bounds.height)),aspect:Float(bounds.width/bounds.height))
        session.camera.zoom(scale:2)
        var target = session.camera; target.look(at:direction)
        animate(to:target)
    }

    @objc private func tap(_ g: UITapGestureRecognizer) {
        guard g.state == .ended, !panActive, !pinching, bounds.width > 0, bounds.height > 0 else { return }
        let p = g.location(in:self)
        let point = SIMD2(Float(2*p.x/bounds.width-1),Float(1-2*p.y/bounds.height))
        let size = SIMD2(Float(bounds.width),Float(bounds.height))
        let camera = session.camera
        if input.measuring {
            let direction = simd_transpose(input.equatorialToWorld) * camera.ray(normalizedPoint: point, aspect: Float(bounds.width/bounds.height))
            if let start = measurementStart {
                let degrees = acos(max(-1,min(1,simd_dot(start,direction))))*180 / .pi
                onMeasurement?(Double(degrees)); measurementStart = nil
            } else { measurementStart = direction; onMeasurement?(nil) }
            return
        }
        if let body = annotations.solarLabel(at:p) ?? SolarSystemRenderer.select(input:input,camera:camera,point:point,size:size,interpolated:renderer != nil && !reduceMotion) {
            onSolarSelection?(body); UISelectionFeedbackGenerator().selectionChanged(); return
        }
        if annotations.dynamicObject(at:p) { onDynamicSelection?(); return }
        if let target = annotations.meteorObject(at:p) { onMeteorSelection?(target); return }
        if let object = annotations.deepSkyObject(at: p) { onDeepSkySelection?(object); return }
        if let constellation = annotations.constellationLabel(at:p) {
            onConstellationSelection?(constellation); UISelectionFeedbackGenerator().selectionChanged(); return
        }
        if let best = StarSelectionEngine.select(input:input,camera:camera,point:point,size:size) { onSelection?(best); UISelectionFeedbackGenerator().selectionChanged() }
        else if let constellation = ConstellationSelectionService.select(input:input,camera:camera,point:point,size:size) {
            onConstellationSelection?(constellation); UISelectionFeedbackGenerator().selectionChanged()
        } else { onSelection?(nil) }
    }
}
