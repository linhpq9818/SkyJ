import simd
import Foundation

/// Uniform grid over normalized equatorial vectors. A query visits only cells intersecting its chord-radius bounding box.
struct StarSpatialIndex: Sendable {
    private static let resolution = 32
    private let buckets: [Int: [Int]]

    init(vertices: [StarVertex]) {
        var buckets: [Int: [Int]] = [:]
        for (index, vertex) in vertices.enumerated() {
            let p = vertex.positionAndMagnitude
            buckets[Self.key(Self.cell(p.x), Self.cell(p.y), Self.cell(p.z)), default: []].append(index)
        }
        self.buckets = buckets
    }

    private static func cell(_ component: Float) -> Int {
        min(resolution - 1, max(0, Int((component + 1) * Float(resolution) / 2)))
    }

    private static func key(_ x: Int, _ y: Int, _ z: Int) -> Int {
        (x * resolution + y) * resolution + z
    }

    func forEachCandidate(center: SIMD3<Float>, chordRadius: Float, rejectOutsideSphere: Bool = false, _ visit: (Int) -> Void) {
        let radius = min(2, max(0, chordRadius))
        let lower = center - SIMD3(repeating: radius)
        let upper = center + SIMD3(repeating: radius)
        for x in Self.cell(lower.x)...Self.cell(upper.x) {
            for y in Self.cell(lower.y)...Self.cell(upper.y) {
                for z in Self.cell(lower.z)...Self.cell(upper.z) {
                    if let indices = buckets[Self.key(x, y, z)] {
                        if rejectOutsideSphere {
                            let cellSize = 2 / Float(Self.resolution)
                            let minimum = SIMD3(Float(x), Float(y), Float(z)) * cellSize - SIMD3(repeating: 1)
                            let maximum = minimum + SIMD3(repeating: cellSize)
                            let closest = simd_clamp(center, minimum, maximum)
                            guard simd_length_squared(closest - center) <= radius * radius + 0.000001 else { continue }
                        }
                        for index in indices { visit(index) }
                    }
                }
            }
        }
    }
}

/// A conservative equatorial spherical cap enclosing the rectangular viewport.
/// The refraction allowance covers the displacement of geometric directions;
/// expanding the viewport in points also retains stars whose discs meet its edges.
struct SkyVisibilityCap {
    let center: SIMD3<Float>
    let radius: Float

    init(input: SkyRenderInput, camera: SkyCamera, size: CGSize, padding: Float) {
        let height = max(1, Float(size.height))
        let aspect = Float(size.width) / height
        center = simd_normalize(simd_transpose(input.equatorialToWorld) * camera.forward)
        let tangent = camera.tangentHalfFOV * simd_length(SIMD2(aspect + 2 * padding / height, 1 + 2 * padding / height))
        radius = atan(tangent) + (camera.appliesRefraction ? 2 * .pi / 180 : 0) + 0.0001
    }

    func separation(from other: SkyVisibilityCap) -> Float {
        // Chord distance is numerically stable even for tiny camera movements.
        2 * asin(min(1, simd_length(center - other.center) / 2))
    }
}

/// Cache a padded candidate set. Every frame still projects and filters candidates
/// against its exact camera and magnitude limit. A missed containment test always
/// refreshes immediately, including fast pans and zoom-out gestures.
struct SkyVisibilityCache {
    private var identity: UUID?
    private var cap: SkyVisibilityCap?
    private var expandedRadius: Float = 0
    private var lastRefresh: TimeInterval = 0
    private(set) var indices: [UInt32] = []
    private(set) var generation = 0
    private(set) var hits = 0
    private(set) var invalidations = 0

    mutating func update(identity: UUID, cap requested: SkyVisibilityCap, index: StarSpatialIndex,
                         timestamp: TimeInterval, sparseIndices: [Int]? = nil, vertices: [StarVertex]? = nil) {
        let margin = max(0.5 * Float.pi / 180, min(5 * Float.pi / 180, requested.radius * 0.25))
        if self.identity == identity, let cap {
            let extent = cap.separation(from: requested) + requested.radius
            if extent <= expandedRadius && (extent <= expandedRadius - margin * 0.5 || timestamp - lastRefresh < 1.0 / 15) {
                hits += 1
                return
            }
        }
        self.identity = identity
        cap = requested
        expandedRadius = min(.pi, requested.radius + margin)
        lastRefresh = timestamp
        generation += 1
        invalidations += 1
        indices.removeAll(keepingCapacity: true)
        let chord = 2 * sin(expandedRadius / 2)
        if let sparseIndices, let vertices {
            // Named stars are a small, already sorted subset. A direct cap test
            // avoids walking thousands of empty or irrelevant spatial cells.
            for candidate in sparseIndices {
                let v = vertices[candidate].positionAndMagnitude
                let direction = SIMD3(v.x, v.y, v.z)
                if simd_length_squared(direction - requested.center) <= chord * chord + 0.000001 {
                    indices.append(UInt32(candidate))
                }
            }
        } else {
            index.forEachCandidate(center: requested.center, chordRadius: chord, rejectOutsideSphere: true) { candidate in
                indices.append(UInt32(candidate))
            }
            indices.sort()
        }
    }

    func prefixCount(below limit: Int) -> Int {
        var low = 0, high = indices.count
        while low < high {
            let middle = (low + high) / 2
            if indices[middle] < UInt32(limit) { low = middle + 1 } else { high = middle }
        }
        return low
    }
}
