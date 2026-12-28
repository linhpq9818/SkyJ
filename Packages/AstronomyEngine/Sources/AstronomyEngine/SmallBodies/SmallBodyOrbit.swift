import Foundation
import simd

public struct SmallBodyOrbit: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let classification: String
    public let epochTDB: Double
    public let solution: String
    public let eccentricity: Double
    public let semimajorAxis: Double
    public let inclination: Double
    public let node: Double
    public let argument: Double
    public let meanAnomaly: Double
    public let meanMotion: Double
    public let nearEarth: Bool
    public let comet: Bool
    public let conditionCode: String?
    public let downloaded: Date
    public init(id: String, name: String, classification: String, epochTDB: Double, solution: String,
                eccentricity: Double, semimajorAxis: Double, inclination: Double, node: Double,
                argument: Double, meanAnomaly: Double, meanMotion: Double, nearEarth: Bool,
                comet: Bool, conditionCode: String?, downloaded: Date) {
        self.id = id; self.name = name; self.classification = classification; self.epochTDB = epochTDB
        self.solution = solution; self.eccentricity = eccentricity; self.semimajorAxis = semimajorAxis
        self.inclination = inclination; self.node = node; self.argument = argument
        self.meanAnomaly = meanAnomaly; self.meanMotion = meanMotion; self.nearEarth = nearEarth
        self.comet = comet; self.conditionCode = conditionCode; self.downloaded = downloaded
    }
    public var valid: Bool {
        !id.isEmpty && !name.isEmpty &&
        [epochTDB,eccentricity,semimajorAxis,inclination,node,argument,meanAnomaly,meanMotion].allSatisfy(\.isFinite) &&
        eccentricity >= 0 && ((eccentricity < 1 && semimajorAxis > 0) || (eccentricity > 1 && semimajorAxis < 0)) && (0...180).contains(inclination) && meanMotion > 0
    }
    /// Conservative display interval around osculation. Accuracy is not guaranteed inside it,
    /// especially for close encounters and comets with nongravitational acceleration.
    public var validityDays: Double { nearEarth || comet ? 30 : 180 }
    public func position(context: ObservationContext, heightMeters: Double = 0) throws -> SmallBodyPosition {
        guard valid, abs(context.julianDate-epochTDB) <= validityDays else { throw SmallBodyError.epochUnavailable }
        let year = 2000+(context.julianDate-2451545)/365.2425
        let jd = context.julianDate + SolarSystemCalculator.deltaT(year: year)/86400
        let extended = context.julianDate >= 2469807.5
        func earth(_ instant: Double) -> SIMD3<Double> {
            PlanetaryEphemeris.heliocentric(index: 2, jd: instant, extended: extended) -
                LunarEphemeris.vector(julianTT: instant, precession: context.precessionTransform)/(1+81.300569)
        }
        let observer = earth(jd)+SolarSystemCalculator.observerVector(context: context, heightMeters: heightMeters)
        var emission = jd
        var vector = SIMD3<Double>.zero
        for _ in 0..<3 {
            vector = try heliocentric(jd: emission)-observer
            emission = jd-simd_length(vector)/173.1446326847
        }
        let distance = simd_length(vector)
        guard distance.isFinite, distance > 0 else { throw SmallBodyError.invalidOrbit }
        let direction = simd_normalize(context.equatorialToLocalTransform * vector)
        return SmallBodyPosition(date: context.date, horizontal: CoordinateConverter.horizontalCoordinate(fromUnitDirection: direction),
                                 direction: direction, distanceAU: distance)
    }
    /// Elliptical and hyperbolic Kepler equations and J2000 ecliptic -> equatorial rotation.
    private func heliocentric(jd: Double) throws -> SIMD3<Double> {
        let radians = Double.pi/180
        let m = (meanAnomaly+meanMotion*(jd-epochTDB))*radians
        let x: Double, y: Double
        if eccentricity < 1 {
            let normalized = m.truncatingRemainder(dividingBy: 2 * .pi)
            var e = eccentricity > 0.8 ? (normalized >= 0 ? Double.pi : -Double.pi) : normalized
            var converged = false
            for _ in 0..<50 {
                let correction = (e-eccentricity*sin(e)-normalized)/(1-eccentricity*cos(e))
                e -= correction
                if abs(correction) < 1e-12 { converged = true; break }
            }
            guard converged else { throw SmallBodyError.invalidOrbit }
            x = semimajorAxis*(cos(e)-eccentricity)
            y = semimajorAxis*sqrt(1-eccentricity*eccentricity)*sin(e)
        } else {
            // Hyperbolic Kepler equation, with negative osculating semi-major axis.
            var h = asinh(m/eccentricity)
            var converged = false
            for _ in 0..<50 {
                let correction = (eccentricity*sinh(h)-h-m)/(eccentricity*cosh(h)-1)
                h -= correction
                if abs(correction) < 1e-12 { converged = true; break }
            }
            guard converged else { throw SmallBodyError.invalidOrbit }
            let a = -semimajorAxis
            x = a*(eccentricity-cosh(h))
            y = a*sqrt(eccentricity*eccentricity-1)*sinh(h)
        }
        let w = argument*radians, i = inclination*radians, o = node*radians
        let xp = cos(w)*x-sin(w)*y, yp = sin(w)*x+cos(w)*y
        let ecliptic = SIMD3(cos(o)*xp-sin(o)*cos(i)*yp, sin(o)*xp+cos(o)*cos(i)*yp, sin(i)*yp)
        let eps = 84381.448/3600*radians
        return SIMD3(ecliptic.x, cos(eps)*ecliptic.y-sin(eps)*ecliptic.z, sin(eps)*ecliptic.y+cos(eps)*ecliptic.z)
    }
}

public struct SmallBodyPosition: Sendable {
    public let date: Date
    public let horizontal: HorizontalCoordinate
    public let direction: SIMD3<Double>
    public let distanceAU: Double
}
public enum SmallBodyError: Error { case invalidOrbit, epochUnavailable, unsupportedOrbit }
