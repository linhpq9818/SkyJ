import Foundation
import simd
import AstronomyEngine

struct ResolvedConstellation: Sendable {
    let definition: Constellation
    let range: Range<Int>
    let starIndices: [Int]
    let anchor: SIMD3<Float>?
    let angularRadiusDegrees: Float
    let missingEndpoints: Int
    let usesFallback: Bool
    let artworkDirections: [SIMD3<Float>]
    let artworkStarIndices: [Int]
    let boundaryVertices: [SIMD4<Float>]
}

struct ConstellationGeometry: Sendable {
    let objects: [ResolvedConstellation]
    let vertices: [SIMD4<Float>]
    let endpointIndices: Set<Int>

    init(definitions: [Constellation], records: [StarRenderRecord], vertices stars: [StarVertex]) {
        var aliases: [String: Int] = [:]
        var required = Set<String>()
        for definition in definitions {
            for segment in definition.segments + definition.fallbackSegments { required.insert(segment.first); required.insert(segment.second) }
            for anchor in definition.artwork?.anchors ?? [] { required.insert(anchor.starID) }
        }
        var memberIndices: [String: [Int]] = [:]
        for (index, star) in records.enumerated() {
            if let con = star.constellation, memberIndices[con, default: []].count < 12 { memberIndices[con, default: []].append(index) }
            let references: [String?] = [star.id, star.hip.map { "HIP \($0)" }, star.hr.map { "HR \($0)" }]
            for alias in references.compactMap({ $0 }) where required.contains(alias) && aliases[alias] == nil {
                aliases[alias] = index
            }
        }
        func direction(_ index: Int) -> SIMD3<Float> {
            let p = stars[index].positionAndMagnitude
            return SIMD3(p.x, p.y, p.z)
        }
        var objects: [ResolvedConstellation] = []
        var vertices: [SIMD4<Float>] = []
        var endpointIndices = Set<Int>()
        for definition in definitions {
            let missing = Set(definition.segments.flatMap { [$0.first, $0.second] }.filter { aliases[$0] == nil })
            let fallback = !missing.isEmpty && !definition.fallbackSegments.isEmpty && definition.fallbackSegments.allSatisfy { aliases[$0.first] != nil && aliases[$0.second] != nil }
            let segments = fallback ? definition.fallbackSegments : definition.segments
            let start = vertices.count
            var indices = Set<Int>()
            for segment in segments {
                guard let a = aliases[segment.first], let b = aliases[segment.second], a != b else { continue }
                indices.insert(a); indices.insert(b)
                vertices.append(contentsOf: Self.arc(from: direction(a), to: direction(b), trim: true))
            }
            endpointIndices.formUnion(indices)
            let members = indices.isEmpty ? (memberIndices[definition.id] ?? []) : indices.sorted()
            let sum = members.reduce(SIMD3<Float>.zero) { $0 + direction($1) }
            let anchor = simd_length(sum) > 0.0001 ? simd_normalize(sum) : nil
            var radius: Float = 0
            if let anchor {
                for index in members {
                    let cosine = max(-1, min(1, simd_dot(anchor, direction(index))))
                    radius = max(radius, acos(cosine) * 180 / .pi)
                }
            }
            let artworkIndices = definition.artwork?.anchors.compactMap { aliases[$0.starID] } ?? []
            let artwork = artworkIndices.map(direction)
            var boundaries: [SIMD4<Float>] = []
            let toJ2000 = PrecessionCalculator.constellationBoundaryRotation.transpose
            for edge in definition.boundaryEdgesB1875 ?? [] {
                guard edge.points.count == 2 else { continue }
                let a = edge.points[0], b = edge.points[1]
                let span = max(abs(b.raDegrees-a.raDegrees),abs(b.decDegrees-a.decDegrees))
                let count = max(1,Int(ceil(span/0.5)))
                func sample(_ t: Double) -> SIMD4<Float> {
                    let ra = (a.raDegrees+(b.raDegrees-a.raDegrees)*t)*Double.pi/180
                    let dec = (a.decDegrees+(b.decDegrees-a.decDegrees)*t)*Double.pi/180
                    let vector = toJ2000 * SIMD3(cos(dec)*cos(ra),cos(dec)*sin(ra),sin(dec))
                    return SIMD4(Float(vector.x),Float(vector.y),Float(vector.z),0)
                }
                for i in 0..<count { boundaries += [sample(Double(i)/Double(count)),sample(Double(i+1)/Double(count))] }
            }
            for polygon in definition.boundaries ?? definition.boundary.map({ [$0] }) ?? [] {
                let directions = polygon.points.compactMap { point -> SIMD3<Float>? in
                    guard let coordinate = try? EquatorialCoordinate(rightAscensionHours: point.raDegrees / 15, declinationDegrees: point.decDegrees) else { return nil }
                    return SIMD3<Float>(CoordinateConverter.equatorialVector(coordinate))
                }
                if directions.count > 2, directions.count == polygon.points.count {
                    for (a,b) in zip(directions, Array(directions.dropFirst()) + [directions[0]]) {
                        boundaries.append(contentsOf: Self.arc(from: a, to: b, trim: false))
                    }
                }
            }
            objects.append(ResolvedConstellation(definition: definition, range: start..<vertices.count, starIndices: members,
                                                  anchor: anchor, angularRadiusDegrees: radius, missingEndpoints: missing.count,
                                                  usesFallback: fallback, artworkDirections: artwork, artworkStarIndices: artworkIndices, boundaryVertices: boundaries))
        }
        self.objects = objects
        self.vertices = vertices
        self.endpointIndices = endpointIndices
    }

    private static func arc(from a: SIMD3<Float>, to b: SIMD3<Float>, trim: Bool) -> [SIMD4<Float>] {
        let angle = acos(max(-1, min(1, simd_dot(a, b))))
        guard angle > 0.00001, angle < .pi - 0.00001 else { return [] }
        let count = max(1, Int(ceil(angle / (2 * .pi / 180))))
        let gap = trim ? min(angle * 0.1, 0.10 * .pi / 180) : 0
        let rotation = simd_quatf(from: a, to: b)
        func point(_ fraction: Float) -> SIMD4<Float> {
            let t = (gap + fraction * (angle - 2 * gap)) / angle
            let p = simd_slerp(simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0)), rotation, t).act(a)
            return SIMD4(p.x, p.y, p.z, 0)
        }
        return (0..<count).flatMap { i in [point(Float(i) / Float(count)), point(Float(i + 1) / Float(count))] }
    }
}

enum ConstellationRenderer {
    /// Clip the segment against the ground and camera near plane before perspective projection.
    static func project(_ a: SIMD4<Float>, _ b: SIMD4<Float>, input: SkyRenderInput, camera: SkyCamera, aspect: Float) -> (SIMD2<Float>, SIMD2<Float>)? {
        var first = input.equatorialToWorld * SIMD3(a.x, a.y, a.z)
        var second = input.equatorialToWorld * SIMD3(b.x, b.y, b.z)
        func clip(_ a: inout SIMD3<Float>, _ b: inout SIMD3<Float>, _ da: Float, _ db: Float) -> Bool {
            if da < 0 && db < 0 { return false }
            if da < 0 { a += (b - a) * (da / (da - db)) }
            else if db < 0 { b += (a - b) * (db / (db - da)) }
            return true
        }
        if !input.showsBelow {
            let a = first.y, b = second.y
            guard clip(&first, &second, a, b) else { return nil }
        }
        var p = camera.orientation.inverse.act(camera.apparentDirection(first)), q = camera.orientation.inverse.act(camera.apparentDirection(second))
        let dp = -p.z - 0.001, dq = -q.z - 0.001
        guard clip(&p, &q, dp, dq) else { return nil }
        let t = camera.tangentHalfFOV
        func project(_ v: SIMD3<Float>) -> SIMD2<Float> { camera.projectionSigns * SIMD2(v.x / (-v.z * t * aspect), v.y / (-v.z * t)) }
        return (project(p), project(q))
    }
}
