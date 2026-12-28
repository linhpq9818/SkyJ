import Foundation
import simd
import AstronomyEngine

// Display palette values are sRGB. Metal's sRGB render target expects linear
// output; convert once when constructing immutable render vertices.
enum SkyRenderColor {
    static func linear(_ rgb: SIMD3<Float>) -> SIMD3<Float> {
        func component(_ value: Float) -> Float { value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4) }
        return SIMD3(component(rgb.x), component(rgb.y), component(rgb.z))
    }

    static func sRGB(_ rgb: SIMD3<Float>) -> SIMD3<Float> {
        func component(_ value: Float) -> Float { value <= 0.0031308 ? value * 12.92 : 1.055 * pow(value, 1 / 2.4) - 0.055 }
        return SIMD3(component(rgb.x), component(rgb.y), component(rgb.z))
    }
}

enum SkyVisualStyle {
    static let unfocusedLineOpacity: Float = 0.62
    static let deepSkyTint = SIMD3<Float>(0.54, 0.62, 0.75)
    static let deepSkyLinearTint = SkyRenderColor.linear(deepSkyTint)

    static func deepSkyOpacity(fov: Float) -> Float {
        let zoom = min(1, max(0, (55 - fov) / 45))
        return 0.34 + 0.32 * zoom * zoom * (3 - 2 * zoom)
    }
}

/// Visual plane only. Renderer axes are east, up, south, so local ENU up
/// is the Y component. No observer elevation enters the projection.
struct SkyGroundProjection {
    static let eyeHeight: Float = 1.65
    static let minimumOpacity: Float = 0.20
    private static let opacityProfile: [(altitude: Float, opacity: Float)] = [
        (-90, minimumOpacity), (-60, minimumOpacity), (-45, 0.25),
        (-30, 0.35), (-15, 0.60), (0, 0.85), (15, 1)
    ]

    static func opacity(altitude: Float) -> Float {
        guard altitude > opacityProfile[0].altitude else { return minimumOpacity }
        for i in 1..<opacityProfile.count {
            let upper = opacityProfile[i]
            guard altitude < upper.altitude else { continue }
            let lower = opacityProfile[i - 1]
            let t = (altitude - lower.altitude) / (upper.altitude - lower.altitude)
            let eased = t * t * t * (10 + t * (6 * t - 15))
            return min(1, max(minimumOpacity, lower.opacity + (upper.opacity - lower.opacity) * eased))
        }
        return 1
    }

    let opacity: Float
    let altitude: Float
    // Unnormalized ray height = dot(plane, (ndc.x, ndc.y, 1)).
    let plane: SIMD3<Float>
    let basis: simd_float3x3

    init(camera: SkyCamera, aspect: Float, showsBelow: Bool) {
        let tangent = camera.tangentHalfFOV
        let rotation = camera.projectionBasis
        basis = simd_float3x3(columns: (rotation.columns.0 * (tangent * aspect),
                                        rotation.columns.1 * tangent, -rotation.columns.2))
        plane = SIMD3(basis.columns.0.y, basis.columns.1.y, basis.columns.2.y)
        altitude = asin(min(1, max(-1, camera.forward.y))) * 180 / .pi
        opacity = showsBelow ? Self.opacity(altitude: altitude) : 1
    }

    /// Clip a strip along the dominant axis. A fully upward viewport needs
    /// no ground draw. The rasterizer clips the far edge to the viewport.
    var strip: SIMD4<Float>? { Self.lowerStrip(plane) }
    var skyStrip: SIMD4<Float>? { Self.lowerStrip(-plane) }
    // Conservative upper bound for the ridge mask's +0.08 sine elevation.
    // Only the silhouette itself covers rays above the mathematical horizon.
    var landscapeStrip: SIMD4<Float>? {
        let longest = sqrt(1 + simd_length_squared(basis.columns.0) + simd_length_squared(basis.columns.1))
        return Self.lowerStrip(plane - SIMD3(0, 0, 0.08 * longest))
    }

    private static func lowerStrip(_ plane: SIMD3<Float>) -> SIMD4<Float>? {
        let extent = abs(plane.x) + abs(plane.y)
        guard plane.z < extent else { return nil }
        let swapAxes = abs(plane.x) > abs(plane.y)
        let a = swapAxes ? plane.y : plane.x
        let b = swapAxes ? plane.x : plane.y
        let side: Float = b < 0 ? 1 : -1
        if plane.z <= -extent { return SIMD4(-side, -side, side, swapAxes ? 1 : 0) }
        return SIMD4((a - plane.z) / b, (-a - plane.z) / b, side, swapAxes ? 1 : 0)
    }
}

struct StarVertex: Sendable {
    let positionAndMagnitude: SIMD4<Float>
    let color: SIMD4<Float>
}

struct RenderStar: Sendable {
    let id: String
    let name: String?
    let magnitude: Double
    var displayName: String { name ?? id }
}

struct SkyRenderCatalog: Sendable {
    let identity = UUID()
    let stars: [RenderStar]
    let vertices: [StarVertex]
    let constellations: ConstellationGeometry
    let artworkMeshes: [SkyArtworkGeometry]
    var constellationVertices: [SIMD4<Float>] { constellations.vertices }
    let labelIndices: [Int]
    let starIndices: [Star.ID: Int]
    let spatialIndex: StarSpatialIndex

    init(stars inputStars: [Star]) {
        self.init(records: inputStars.compactMap(StarRenderRecord.init(star:)))
    }

    init(records: [StarRenderRecord], definitions: [Constellation] = []) {
        let alreadySorted = zip(records, records.dropFirst()).allSatisfy { $0.0.magnitude <= $0.1.magnitude }
        let stars = alreadySorted ? records : records.sorted { $0.magnitude == $1.magnitude ? $0.id < $1.id : $0.magnitude < $1.magnitude }
        self.stars = stars.map { RenderStar(id: $0.id, name: $0.name, magnitude: $0.magnitude) }
        var vertices = stars.map { star in
            let color = Self.color(for: star.spectralType, colorIndex: star.colorIndex)
            let rgb = SkyRenderColor.linear(SIMD3(color.x, color.y, color.z))
            return StarVertex(positionAndMagnitude: SIMD4(star.direction.x, star.direction.y, star.direction.z, Float(star.magnitude)),
                              color: SIMD4(rgb.x, rgb.y, rgb.z, 0))
        }
        let indices = Dictionary(uniqueKeysWithValues: stars.enumerated().map { ($0.element.id, $0.offset) })
        starIndices = indices
        labelIndices = stars.indices.filter { stars[$0].name != nil }
        let constellationGeometry = ConstellationGeometry(definitions: definitions, records: stars, vertices: vertices)
        // The spare stellar color component carries a line-endpoint flag.
        // This preserves endpoint visibility while ordinary stars fade at the
        // magnitude cutoff, without changing the vertex ABI or catalog data.
        for index in constellationGeometry.endpointIndices {
            let v = vertices[index]
            vertices[index] = StarVertex(positionAndMagnitude: v.positionAndMagnitude, color: SIMD4(v.color.x, v.color.y, v.color.z, 1))
        }
        self.vertices = vertices
        spatialIndex = StarSpatialIndex(vertices: vertices)
        constellations = constellationGeometry
        artworkMeshes = constellationGeometry.objects.compactMap(SkyArtworkGeometry.init(item:))
    }

    private static func color(for spectralType: String?, colorIndex: Double?) -> SIMD4<Float> {
        if let bv = colorIndex, bv.isFinite {
            // Approximate display colors from measured B-V; interpolate blue, white and warm reference colors.
            let anchors: [(Double, SIMD3<Float>)] = [(-0.4, SIMD3(0.61, 0.75, 1)), (0, SIMD3(0.81, 0.90, 1)),
                                                       (0.30, SIMD3(0.97, 0.98, 1)), (0.65, SIMD3(1, 0.94, 0.79)),
                                                       (1.5, SIMD3(1, 0.68, 0.39)), (2.2, SIMD3(1, 0.45, 0.23))]
            var rgb = anchors.last?.1 ?? SIMD3(1, 0.45, 0.23)
            for (a, b) in zip(anchors, anchors.dropFirst()) where bv <= b.0 {
                let t = Float(max(0, min(1, (bv - a.0) / (b.0 - a.0))))
                rgb = a.1 + (b.1 - a.1) * t
                break
            }
            return SIMD4(rgb.x, rgb.y, rgb.z, 1)
        }
        let rgb: SIMD3<Float>
        switch spectralType?.first {
        case "O", "B": rgb = SIMD3(0.64, 0.78, 1.0)
        case "A": rgb = SIMD3(0.84, 0.90, 1.0)
        case "F": rgb = SIMD3(1.0, 0.96, 0.86)
        case "G": rgb = SIMD3(1.0, 0.85, 0.57)
        case "K": rgb = SIMD3(1.0, 0.62, 0.35)
        case "M": rgb = SIMD3(1.0, 0.40, 0.24)
        default: rgb = SIMD3(0.85, 0.90, 1.0)
        }
        return SIMD4(rgb.x, rgb.y, rgb.z, 1)
    }
}

struct CameraFocus: Equatable, Sendable {
    let identity = UUID()
    let direction: SIMD3<Float>
    let animated: Bool
    var angularRadiusDegrees: Float? = nil
}

struct SkyDynamicMarker: Equatable, Sendable {
    let name: String
    let direction: SIMD3<Float>
}

struct SkyRenderInput: Sendable {
    var dynamicMarker: SkyDynamicMarker?
    var dynamicTrail: [SIMD3<Float>] = []
    var meteorTargets: [ObservationTarget] = []
    var measuring = false
    var catalog: SkyRenderCatalog?
    var deepSkyCatalog: DeepSkyRenderCatalog?
    var deepSky: [DeepSkyObject] { deepSkyCatalog?.objects ?? [] }
    var opticalProfile: TelescopeProfile?
    var cameraMode = false
    var cameraFOV: Float?
    var milkyWay = true
    var atmosphere = false
    var refraction = false
    var extinction: Float = 0.2
    var lightPollution: Float = 0
    var equatorialGrid = false
    var horizontalGrid = false
    var ecliptic = false
    var celestialEquator = false
    var meridian = false
    var nightVision = false
    var showsDeepSky = true
    var showsMeteors = true
    var solarAltitude: Float { solarSystem?.objects.first(where: { $0.body == .sun }).map { Float($0.position.horizontal.altitudeDegrees) } ?? -18 }
    func skyVisibilityLimit(camera: SkyCamera, below: Bool = false) -> Float {
        guard atmosphere, !cameraMode else { return 25 }
        // Approximate visual limiting magnitude for a clear reference sky.
        // Zoom progressively admits fainter objects as an optical-assistance display.
        // Daylight at the observer cannot determine visibility through Earth.
        let daylight = below ? 0 : max(0,min(1,(solarAltitude+18)/18))
        let darkLimit = 6.5-4*lightPollution
        let zoomAllowance = max(0,2*log2(65/camera.verticalFieldOfViewDegrees))
        return darkLimit*(1-daylight)-2.5*daylight+zoomAllowance
    }
    var selectedDeepSky: DeepSkyObject?
    var guidanceDeepSky = false
    var solarSystem: SolarSystemRenderState?
    var selectedSolarBody: SolarSystemBody?
    var guidanceSolarBody: SolarSystemBody?
    var showsSun = true
    var showsMoon = true
    var showsPlanets = true
    var showsSolarLabels = true
    var showsPlanetGlow = true
    var equatorialToWorld = matrix_identity_float3x3
    var magnitudeLimit: Float = 3.5
    var showsStars = true
    var showsConstellations = true
    var showsConstellationNames = true
    var showsArtwork = false
    var cinematicEffects = true
    var showsBoundaries = false
    var constellationOpacity: Float = 0.4
    var artworkOpacity: Float = 0.2
    var selectedConstellationID: ConstellationID?
    var guidanceConstellationID: ConstellationID?
    var showsHorizon = true
    var showsCardinals = true
    var showsBelow = false
    var brightness: Float = 1
    var showsLabels = true
    var guidanceStarID: Star.ID?
    var selectedStarID: Star.ID?
    var focus: CameraFocus?
    var zoomReset = UUID()
    /// Compare only lightweight inputs and resource identities, never catalog arrays.
    func hasSameRenderState(as other: SkyRenderInput) -> Bool {
        guard catalog?.identity == other.catalog?.identity, solarSystem?.identity == other.solarSystem?.identity,
              equatorialToWorld.columns.0 == other.equatorialToWorld.columns.0,
              equatorialToWorld.columns.1 == other.equatorialToWorld.columns.1,
              equatorialToWorld.columns.2 == other.equatorialToWorld.columns.2 else { return false }
        guard dynamicTrail == other.dynamicTrail, measuring == other.measuring, milkyWay == other.milkyWay, refraction == other.refraction, atmosphere == other.atmosphere, extinction == other.extinction,
              lightPollution == other.lightPollution, equatorialGrid == other.equatorialGrid, horizontalGrid == other.horizontalGrid,
              ecliptic == other.ecliptic, celestialEquator == other.celestialEquator, meridian == other.meridian,
              nightVision == other.nightVision, showsDeepSky == other.showsDeepSky, showsMeteors == other.showsMeteors,
              meteorTargets == other.meteorTargets, dynamicMarker == other.dynamicMarker, opticalProfile == other.opticalProfile, cameraMode == other.cameraMode, cameraFOV == other.cameraFOV, deepSkyCatalog?.identity == other.deepSkyCatalog?.identity, selectedDeepSky == other.selectedDeepSky, guidanceDeepSky == other.guidanceDeepSky,
              selectedSolarBody == other.selectedSolarBody, guidanceSolarBody == other.guidanceSolarBody,
              selectedConstellationID == other.selectedConstellationID, guidanceConstellationID == other.guidanceConstellationID,
              selectedStarID == other.selectedStarID, guidanceStarID == other.guidanceStarID,
              focus?.identity == other.focus?.identity, zoomReset == other.zoomReset else { return false }
        guard showsSun == other.showsSun, showsMoon == other.showsMoon, showsPlanets == other.showsPlanets,
              showsSolarLabels == other.showsSolarLabels, showsPlanetGlow == other.showsPlanetGlow,
              showsStars == other.showsStars, showsConstellations == other.showsConstellations,
              showsConstellationNames == other.showsConstellationNames, showsArtwork == other.showsArtwork, cinematicEffects == other.cinematicEffects,
              showsBoundaries == other.showsBoundaries, showsHorizon == other.showsHorizon,
              showsCardinals == other.showsCardinals, showsBelow == other.showsBelow, showsLabels == other.showsLabels else { return false }
        return magnitudeLimit == other.magnitudeLimit && brightness == other.brightness &&
            constellationOpacity == other.constellationOpacity && artworkOpacity == other.artworkOpacity
    }

    func visibleVertexCount(camera: SkyCamera) -> Int {
        guard showsStars, let vertices = catalog?.vertices else { return 0 }
        // The sorted prefix must include both hemispheres in a mixed viewport.
        // Per-object eligibility is decided using geometric altitude.
        let limit = stellarMagnitudeLimit(camera: camera, below: showsBelow)
        var low = 0, high = vertices.count
        while low < high {
            let middle = (low + high) / 2
            if vertices[middle].positionAndMagnitude.w <= limit { low = middle + 1 } else { high = middle }
        }
        return low
    }
    var selectedIndex: Int? { selectedStarID.flatMap { catalog?.starIndices[$0] } }

    func effectiveMagnitude(camera: SkyCamera, below: Bool = false) -> Float {
        magnitudeLimitForView(camera: camera, stellar: false, below: below)
    }

    func stellarMagnitudeLimit(camera: SkyCamera, below: Bool = false) -> Float {
        magnitudeLimitForView(camera: camera, stellar: true, below: below)
    }

    private func magnitudeLimitForView(camera: SkyCamera, stellar: Bool, below: Bool) -> Float {
        let maximum = catalog?.vertices.last?.positionAndMagnitude.w ?? 10.5
        // Interpolate each continuous FOV interval. Below 8 degrees the full catalog is eligible.
        let fov = camera.verticalFieldOfViewDegrees
        func interpolate(_ wide: Float, _ narrow: Float, _ bright: Float, _ faint: Float) -> Float {
            bright + (faint - bright) * ((wide - fov) / (wide - narrow))
        }
        let limit: Float
        switch fov {
        case 80...: limit = 5.5
        case 60..<80: limit = interpolate(80, 60, 5.5, 6.5)
        case 40..<60: limit = interpolate(60, 40, 6.5, 7.5)
        case 20..<40: limit = interpolate(40, 20, 7.5, 9)
        case 10..<20: limit = interpolate(20, 10, 9, 10.5)
        case 8..<10: limit = interpolate(10, 8, 10.5, max(10.5, maximum))
        default: limit = max(10.5, maximum)
        }
        // Admit more real stars at wide fields without changing the DSO or
        // label cutoffs. Taper the allowance away as the catalog fills in.
        let t = min(1, max(0, (fov - 10) / 50))
        let allowance: Float = stellar ? 0.75 * t * t * (3 - 2 * t) : 0
        return min(magnitudeLimit >= 25 ? maximum : magnitudeLimit, limit + allowance, skyVisibilityLimit(camera: camera, below: below))
    }

    /// A narrow-FOV shoulder lets even the faintest actual catalog entry reach
    /// full opacity once the complete catalog is admitted. The submission count
    /// and user magnitude filter still use the existing effective limit.
    func stellarFadeLimit(camera: SkyCamera, below: Bool = false) -> Float {
        let limit = stellarMagnitudeLimit(camera: camera, below: below)
        guard let maximum = catalog?.vertices.last?.positionAndMagnitude.w, limit >= maximum else { return limit }
        let t = min(1, max(0, (8 - camera.verticalFieldOfViewDegrees) / 3))
        return limit + 0.75 * t * t * (3 - 2 * t)
    }

    func isVisible(index: Int, count: Int) -> Bool { index < count || index == selectedIndex || (showsConstellations && catalog?.constellations.endpointIndices.contains(index) == true) }

}

struct SkyUniforms {
    var equatorialToWorld: simd_float3x3
    var cameraToWorld: simd_float3x3
    var projection: SIMD4<Float>
    var options: SIMD4<Float>
    var atmosphere: SIMD4<Float>
    var display: SIMD4<Float>
    var belowLimits: SIMD4<Float> // stellar fade limit, DSO limit, reserved, reserved
}


struct DeepSkyRenderCatalog: Sendable {
    let identity = UUID()
    let objects: [DeepSkyObject]
    let vertices: [StarVertex]
    let spatialIndex: StarSpatialIndex
    let objectIndices: [String: Int]
    init(objects: [DeepSkyObject]) {
        let sorted = objects.sorted { a, b in
            let first = a.magnitude ?? .infinity, second = b.magnitude ?? .infinity
            return first == second ? a.id < b.id : first < second
        }
        let valid = sorted.compactMap { object -> (DeepSkyObject, StarVertex)? in
            guard let coordinate = object.coordinate else { return nil }
            let vector = SIMD3<Float>(CoordinateConverter.equatorialVector(coordinate))
            return (object,StarVertex(positionAndMagnitude: SIMD4(vector.x,vector.y,vector.z,Float(object.magnitude ?? .infinity)),color: SIMD4(0, 0, 0, object.messier == nil ? 0 : 1)))
        }
        self.objects = valid.map { $0.0 }
        objectIndices = Dictionary(self.objects.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { first, _ in first })
        vertices = valid.map { $0.1 }
        spatialIndex = StarSpatialIndex(vertices: vertices)
    }
}
