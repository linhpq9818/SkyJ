import Foundation
import simd

/// Geometric topocentric ephemerides, sampled at a caller-selected interval.
public struct ObservationEphemeris: Sendable {
    public struct Sample: Sendable {
        public let date: Date
        public let altitude: Double
        public let solarAltitude: Double
        public let moonAltitude: Double
        public let moonIllumination: Double
        public let moonSeparationDegrees: Double
    }
    public let observer: ObserverLocation
    public let height: Double
    private let solar = SolarSystemCalculator()
    public init(observer: ObserverLocation, height: Double = 0) {
        self.observer = observer; self.height = height
    }
    public func positions(at date: Date) throws -> [SolarSystemPosition] {
        try solar.positions(context: ObservationContext(observer: observer, date: date), heightMeters: height)
    }
    public func position(_ body: SolarSystemBody, at date: Date) throws -> SolarSystemPosition {
        try solar.position(body: body, context: ObservationContext(observer: observer, date: date), heightMeters: height)
    }
    public func solarLongitude(at date: Date, j2000: Bool = false) throws -> Double {
        let context = try ObservationContext(observer: observer, date: date)
        let position = try solar.position(body: .sun, context: context, heightMeters: height)
        let vector = CoordinateConverter.equatorialVector(position.equatorial)
        let t = context.julianCenturies
        let obliquity = (23.43929111 - 0.013004167*t - 0.000000164*t*t + 0.000000504*t*t*t) * .pi/180
        let direction = j2000 ? context.precessionTransform.transpose * vector : vector
        let eps = j2000 ? 23.43929111 * .pi/180 : obliquity
        return AngleNormalization.wrapped(atan2(direction.y*cos(eps)+direction.z*sin(eps),direction.x)*180 / .pi, period: 360)
    }
    public func sample(at date: Date, coordinate: EquatorialCoordinate?, body: SolarSystemBody?) throws -> Sample {
        let context = try ObservationContext(observer: observer, date: date)
        let sun = try solar.position(body: .sun, context: context, heightMeters: height)
        let moon = try solar.position(body: .moon, context: context, heightMeters: height)
        let direction: SIMD3<Double>
        if let body {
            switch body {
            case .sun: direction = sun.direction
            case .moon: direction = moon.direction
            default: direction = try solar.position(body:body,context:context,heightMeters:height).direction
            }
        } else if let coordinate {
            direction = try AstronomyEngine().observe(coordinate: coordinate, context: context).direction
        } else { throw AstronomyError.invalidVector }
        return makeSample(date: date, direction: direction, sun: sun, moon: moon)
    }
    public func sample(at date: Date, localDirection: SIMD3<Double>) throws -> Sample {
        let sun = try position(.sun, at: date), moon = try position(.moon, at: date)
        return makeSample(date: date, direction: localDirection, sun: sun, moon: moon)
    }
    private func makeSample(date: Date, direction: SIMD3<Double>, sun: SolarSystemPosition, moon: SolarSystemPosition) -> Sample {
        let altitude = asin(max(-1, min(1, direction.z))) * 180 / .pi
        let separation = acos(max(-1, min(1, simd_dot(direction, moon.direction)))) * 180 / .pi
        return Sample(date: date, altitude: altitude, solarAltitude: sun.horizontal.altitudeDegrees,
                      moonAltitude: moon.horizontal.altitudeDegrees, moonIllumination: moon.illuminatedFraction, moonSeparationDegrees: separation)
    }
}
