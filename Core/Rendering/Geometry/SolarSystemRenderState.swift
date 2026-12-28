import Foundation
import AstronomyEngine
import simd

extension SolarSystemBody {
    var localizedName: String {
        switch self {
        case .sun: String(localized: "Sun")
        case .moon: String(localized: "Moon")
        case .mercury: String(localized: "Mercury")
        case .venus: String(localized: "Venus")
        case .mars: String(localized: "Mars")
        case .jupiter: String(localized: "Jupiter")
        case .saturn: String(localized: "Saturn")
        case .uranus: String(localized: "Uranus")
        case .neptune: String(localized: "Neptune")
        }
    }
    func matches(_ query: String) -> Bool {
        let vietnamese: String = switch self {
        case .sun: "Mặt Trời"
        case .moon: "Mặt Trăng"
        case .mercury: "Sao Thủy"
        case .venus: "Sao Kim"
        case .mars: "Sao Hỏa"
        case .jupiter: "Sao Mộc"
        case .saturn: "Sao Thổ"
        case .uranus: "Sao Thiên Vương"
        case .neptune: "Sao Hải Vương"
        }
        return localizedName.localizedStandardContains(query) || rawValue.localizedStandardContains(query) || vietnamese.localizedStandardContains(query)
    }
}

/// Separate from static stellar vertices. Four float4 fields exactly match MSL SolarBodyVertex.
struct SolarBodyVertex: Sendable {
    let directionAndRadius: SIMD4<Float>
    let colorAndMagnitude: SIMD4<Float>
    let lightAndKind: SIMD4<Float>
    let poleAndRing: SIMD4<Float>
}

struct SolarRenderObject: Sendable {
    let position: SolarSystemPosition
    let vertex: SolarBodyVertex
    var body: SolarSystemBody { position.body }
    var direction: SIMD3<Float> { SIMD3(vertex.directionAndRadius.x,vertex.directionAndRadius.y,vertex.directionAndRadius.z) }
}

struct SolarSystemRenderState: Sendable {
    let identity = UUID()
    let objects: [SolarRenderObject]
    private let previous: [SolarRenderObject]
    private let began: TimeInterval
    private let duration: Double = 0.35
    var isTransitioning: Bool { !previous.isEmpty && ProcessInfo.processInfo.systemUptime-began < duration }

    init(positions: [SolarSystemPosition], previousState: SolarSystemRenderState? = nil) {
        if let previousState, let old = previousState.objects.first?.position.date, let new = positions.first?.date,
           (0...15).contains(new.timeIntervalSince(old)) { previous = previousState.displayObjects }
        else { previous = [] }
        began = ProcessInfo.processInfo.systemUptime
        func world(_ v: SIMD3<Double>) -> SIMD3<Float> { SIMD3(Float(v.x),Float(v.z),-Float(v.y)) }
        objects = positions.map { p in
            let d = world(p.direction), light = world(p.lightDirection)
            let pole = p.poleDirection.map(world) ?? SIMD3<Float>(0,1,0)
            let (color,kind): (SIMD3<Float>,Float) = switch p.body {
            case .sun: (SIMD3(1,0.88,0.54),0)
            case .moon: (SIMD3(0.76,0.78,0.81),1)
            case .mercury: (SIMD3(0.47,0.46,0.43),2)
            case .venus: (SIMD3(1,0.91,0.72),2)
            case .mars: (SIMD3(0.88,0.37,0.18),2)
            case .jupiter: (SIMD3(0.82,0.66,0.49),3)
            case .saturn: (SIMD3(0.87,0.75,0.48),4)
            case .uranus: (SIMD3(0.48,0.86,0.91),2)
            case .neptune: (SIMD3(0.20,0.39,0.87),2)
            }
            let linearColor = SkyRenderColor.linear(color)
            let angularRadius = Float(p.angularDiameterDegrees * .pi / 360)
            // Saturn's A-ring outer radius ≈136,775 km; disc uses mean radius. Colors are illustrative.
            let ringRatio: Float = p.body == .saturn ? 136775/58232.0 : 0
            let vertex = SolarBodyVertex(directionAndRadius: SIMD4(d.x,d.y,d.z,angularRadius),
                colorAndMagnitude: SIMD4(linearColor.x,linearColor.y,linearColor.z,p.apparentMagnitude.map { Float($0) } ?? Float.nan),
                lightAndKind: SIMD4(light.x,light.y,light.z,kind), poleAndRing: SIMD4(pole.x,pole.y,pole.z,ringRatio))
            return SolarRenderObject(position:p,vertex:vertex)
        }
    }

    /// Interpolate between consecutive calculated ephemerides only. Direction, size and light remain tied to real samples.
    var displayObjects: [SolarRenderObject] {
        let t = Float(min(1,max(0,(ProcessInfo.processInfo.systemUptime-began)/duration)))
        guard t < 1,!previous.isEmpty else { return objects }
        return objects.map { item in
            guard let old = previous.first(where:{ $0.body == item.body }) else { return item }
            let a = old.vertex, b = item.vertex
            let vector = a.directionAndRadius + (b.directionAndRadius-a.directionAndRadius)*t
            let direction = simd_normalize(SIMD3(vector.x,vector.y,vector.z))
            let light = a.lightAndKind + (b.lightAndKind-a.lightAndKind)*t
            let pole = a.poleAndRing + (b.poleAndRing-a.poleAndRing)*t
            let vertex = SolarBodyVertex(directionAndRadius:SIMD4(direction.x,direction.y,direction.z,vector.w),colorAndMagnitude:b.colorAndMagnitude,
                lightAndKind:light,poleAndRing:pole)
            return SolarRenderObject(position:item.position,vertex:vertex)
        }
    }
}

enum SolarSystemRenderer {
    static func visible(_ object: SolarRenderObject, input: SkyRenderInput) -> Bool {
        let enabled = switch object.body {
        case .sun: input.showsSun
        case .moon: input.showsMoon
        default: input.showsPlanets
        }
        return enabled && (input.showsBelow || object.direction.y >= -sin(object.vertex.directionAndRadius.w))
    }

    static func radiusPoints(object: SolarRenderObject, camera: SkyCamera, height: Float) -> Float {
        let depth = max(0.0001,simd_dot(camera.forward,camera.apparentDirection(object.direction)))
        let physical = tan(object.vertex.directionAndRadius.w) * height / (2*camera.tangentHalfFOV*depth)
        return max(object.body == .sun || object.body == .moon ? 4 : 2.4, physical)
    }

    static func select(input: SkyRenderInput,camera: SkyCamera,point: SIMD2<Float>,size: SIMD2<Float>,interpolated: Bool = true) -> SolarSystemBody? {
        guard let solar = input.solarSystem, size.x > 0, size.y > 0 else { return nil }
        var selected: SolarSystemBody?, best = Float.infinity
        for item in (interpolated ? solar.displayObjects : solar.objects) where visible(item,input:input) {
            guard let p = camera.project(direction:item.direction,aspect:size.x/size.y) else { continue }
            let delta = simd_length((p-point)*size/2)
            if delta <= max(18,radiusPoints(object:item,camera:camera,height:size.y)+5), delta < best { best = delta; selected = item.body }
        }
        return selected
    }
}
