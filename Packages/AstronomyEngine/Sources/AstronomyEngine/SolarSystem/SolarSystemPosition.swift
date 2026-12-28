import Foundation
import simd

public enum SolarSystemBody: String, CaseIterable, Identifiable, Hashable, Sendable {
    case sun, moon, mercury, venus, mars, jupiter, saturn, uranus, neptune
    public var id: String { rawValue }
    public var isPlanet: Bool { self != .sun && self != .moon }

    // NASA/JPL physical parameters: nominal solar radius and mean planetary/lunar radii in km.
    var radiusKilometers: Double {
        switch self {
        case .sun: 695700
        case .moon: 1737.4
        case .mercury: 2439.7
        case .venus: 6051.8
        case .mars: 3389.5
        case .jupiter: 69911
        case .saturn: 58232
        case .uranus: 25362
        case .neptune: 24622
        }
    }
    var orbitIndex: Int? {
        switch self {
        case .sun, .moon: nil
        case .mercury: 0
        case .venus: 1
        case .mars: 3
        case .jupiter: 4
        case .saturn: 5
        case .uranus: 6
        case .neptune: 7
        }
    }
}

public enum LunarPhase: String, Sendable {
    case newMoon, waxingCrescent, firstQuarter, waxingGibbous, fullMoon, waningGibbous, lastQuarter, waningCrescent
}

public struct SolarSystemPosition: Sendable {
    public let body: SolarSystemBody
    public let date: Date
    /// Geocentric direction with annual aberration, on the mean equator and equinox of date.
    public let equatorial: EquatorialCoordinate
    public let horizontal: HorizontalCoordinate
    public let earthDistanceKilometers: Double
    public let angularDiameterDegrees: Double
    public let apparentMagnitude: Double?
    public let illuminatedFraction: Double
    public let lunarPhase: LunarPhase?
    /// Geocentric lunar elongation in ecliptic longitude, eastward from the Sun, degrees.
    public let lunarElongationDegrees: Double?
    /// Unit vectors in observer ENU axes. The light vector points from the body to the Sun.
    public let direction: SIMD3<Double>
    public let lightDirection: SIMD3<Double>
    public let poleDirection: SIMD3<Double>?
}

public struct SolarRiseSet: Sendable {
    public let rise: Date?
    public let set: Date?
    public let aboveHorizonAllDay: Bool
    public let belowHorizonAllDay: Bool
}
