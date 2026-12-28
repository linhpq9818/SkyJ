import Foundation
import simd

/// Offline low-precision ephemerides for 1900–2100: JPL approximate positions and Meeus lunar series.
/// Mean J2000 Cartesian AU, UTC approximates UT1, TT is estimated with ΔT; TDB≈TT.
/// Light time and first-order annual aberration included; nutation, gravitational deflection, eclipses,
/// polar motion and weather-dependent refraction are omitted. The display uses geometric topocentric altitude.
public struct SolarSystemCalculator: Sendable {
    public static let auKilometers = 149_597_870.7
    private static let lightSpeedAUPerDay = 173.1446326847
    private static let earthMoonMassRatio = 81.300569
    public init() {}

    public func positions(context: ObservationContext, heightMeters: Double = 0) throws(AstronomyError) -> [SolarSystemPosition] {
        try calculate(bodies: SolarSystemBody.allCases, context: context, heightMeters: heightMeters)
    }

    public func position(body: SolarSystemBody, context: ObservationContext, heightMeters: Double = 0) throws(AstronomyError) -> SolarSystemPosition {
        guard let position = try calculate(bodies: [body], context: context, heightMeters: heightMeters).first else { throw .invalidVector }
        return position
    }

    private func calculate(bodies: [SolarSystemBody], context: ObservationContext, heightMeters: Double) throws(AstronomyError) -> [SolarSystemPosition] {
        guard heightMeters.isFinite else { throw .nonFiniteInput }
        let year = 2000 + (context.julianDate - 2451545) / 365.2425
        let jd = context.julianDate + Self.deltaT(year: year)/86400
        // Use the longer-range JPL fit after 2050; its outer-planet errors are larger.
        let extended = context.julianDate >= 2469807.5
        func earth(_ instant: Double) -> SIMD3<Double> {
            let barycenter = PlanetaryEphemeris.heliocentric(index: 2, jd: instant, extended: extended)
            let moon = LunarEphemeris.vector(julianTT: instant, precession: context.precessionTransform)
            return barycenter - moon / (1 + Self.earthMoonMassRatio)
        }
        let observerEarth = earth(jd)
        let velocity = (earth(jd+0.005)-earth(jd-0.005))/0.01
        let beta = velocity / Self.lightSpeedAUPerDay
        let observer = Self.observerVector(context: context, heightMeters: heightMeters)
        let moonAtDate = LunarEphemeris.vector(julianTT: jd, precession: context.precessionTransform)
        func bodyVector(_ body: SolarSystemBody, _ instant: Double) -> SIMD3<Double> {
            if let index = body.orbitIndex { return PlanetaryEphemeris.heliocentric(index: index, jd: instant, extended: extended) }
            if body == .moon { return earth(instant) + LunarEphemeris.vector(julianTT: instant, precession: context.precessionTransform) }
            return .zero
        }
        func aberrated(_ vector: SIMD3<Double>) -> SIMD3<Double> {
            let u = simd_normalize(vector)
            return simd_normalize(u + beta - simd_dot(u,beta)*u)
        }
        var results: [SolarSystemPosition] = []
        for body in bodies {
            var emission = jd
            var heliocentric = bodyVector(body, emission)
            for _ in 0..<3 {
                emission = jd - simd_length(heliocentric-observerEarth)/Self.lightSpeedAUPerDay
                heliocentric = bodyVector(body, emission)
            }
            let geo = heliocentric-observerEarth
            let topocentric = geo-observer
            let earthDistance = simd_length(geo)*Self.auKilometers
            let observerDistance = simd_length(topocentric)*Self.auKilometers
            let mean = simd_normalize(context.precessionTransform * aberrated(geo))
            let direction = simd_normalize(context.equatorialToLocalTransform * aberrated(topocentric))
            let horizontal = CoordinateConverter.horizontalCoordinate(fromUnitDirection: direction)
            let equatorial = CoordinateConverter.equatorialCoordinate(fromUnitDirection: mean, frame: context.meanFrame)
            let diameter = 2*asin(min(1, body.radiusKilometers/observerDistance))*180 / .pi
            let light = body == .sun ? -simd_normalize(topocentric) : -simd_normalize(heliocentric)
            let lightLocal = context.equatorialToLocalTransform * light
            let phaseCosine = body == .sun ? 1 : max(-1,min(1,simd_dot(light,-simd_normalize(topocentric))))
            let phase = acos(phaseCosine)*180 / .pi
            let pole = Self.pole(body, centuries: context.julianCenturies)
            let ringOpening = pole.map { abs(simd_dot($0,-simd_normalize(geo))) } ?? 0
            let magnitude = Self.magnitude(body, phase: phase, heliocentricDistance: simd_length(heliocentric), distance: earthDistance/Self.auKilometers, ringOpening: ringOpening)
            results.append(SolarSystemPosition(body: body, date: context.date, equatorial: equatorial, horizontal: horizontal,
                earthDistanceKilometers: earthDistance, angularDiameterDegrees: diameter, apparentMagnitude: magnitude, illuminatedFraction: (1+phaseCosine)/2,
                lunarPhase: body == .moon ? Self.lunarPhase(degrees: Self.lunarElongation(moon: moonAtDate, sun: -observerEarth)) : nil,
                lunarElongationDegrees: body == .moon ? Self.lunarElongation(moon: moonAtDate, sun: -observerEarth) : nil,
                direction: direction, lightDirection: lightLocal, poleDirection: pole.map { context.equatorialToLocalTransform * $0 }))
        }
        return results
    }

    /// WGS84 geodetic observer, rotated by LMST into mean equatorial axes, then into J2000.
    static func observerVector(context: ObservationContext, heightMeters: Double) -> SIMD3<Double> {
        let latitude = context.latitudeRadians
        let eccentricitySquared = 0.00669437999014
        let n = 6378.137 / sqrt(1-eccentricitySquared*sin(latitude)*sin(latitude))
        let h = heightMeters/1000
        let radius = (n+h)*cos(latitude)
        let lst = context.localMeanSiderealTime.radians
        let ofDate = SIMD3(radius*cos(lst), radius*sin(lst), (n*(1-eccentricitySquared)+h)*sin(latitude))/auKilometers
        return context.precessionTransform.transpose * ofDate
    }

    private static func lunarElongation(moon: SIMD3<Double>, sun: SIMD3<Double>) -> Double {
        let eps = 23.43928 * Double.pi/180
        func longitude(_ v: SIMD3<Double>) -> Double { atan2(v.y*cos(eps)+v.z*sin(eps),v.x) }
        return AngleNormalization.wrapped((longitude(moon)-longitude(sun))*180 / .pi, period: 360)
    }

    private static func lunarPhase(degrees: Double) -> LunarPhase {
        switch degrees {
        case 22.5..<67.5: return .waxingCrescent
        case 67.5..<112.5: return .firstQuarter
        case 112.5..<157.5: return .waxingGibbous
        case 157.5..<202.5: return .fullMoon
        case 202.5..<247.5: return .waningGibbous
        case 247.5..<292.5: return .lastQuarter
        case 292.5..<337.5: return .waningCrescent
        default: return .newMoon
        }
    }

    // IAU rotational pole directions in inertial J2000 axes; sufficient for illustrative band/ring orientation.
    private static func pole(_ body: SolarSystemBody, centuries t: Double) -> SIMD3<Double>? {
        let degrees: (Double,Double)
        switch body {
        case .jupiter: degrees = (268.056595-0.006499*t,64.495303+0.002413*t)
        case .saturn: degrees = (40.589-0.036*t,83.537-0.004*t)
        default: return nil
        }
        let a = degrees.0 * .pi/180, d = degrees.1 * .pi/180
        return SIMD3(cos(d)*cos(a),cos(d)*sin(a),sin(d))
    }

    // Empirical Almanac-style phase laws as tabulated by Paul Schlyter; approximate visual magnitudes.
    // https://stjarnhimlen.se/comp/ppcomp.html section 15.
    // Conjunction magnitudes of the inferior planets are poorly constrained; omit extreme phases.
    private static func magnitude(_ body: SolarSystemBody, phase p: Double, heliocentricDistance r: Double, distance d: Double, ringOpening b: Double) -> Double? {
        if body == .sun { return -26.74 + 5*log10(d) }
        if (body == .mercury || body == .venus) && p > 165 { return nil }
        let base = 5*log10(r*d)
        switch body {
        case .sun: return nil
        case .moon: return 0.23 + base + 0.026*p + 4e-9*pow(p,4)
        case .mercury: return -0.36 + base + 0.027*p + 2.2e-13*pow(p,6)
        case .venus: return -4.34 + base + 0.013*p + 4.2e-7*pow(p,3)
        case .mars: return -1.51 + base + 0.016*p
        case .jupiter: return -9.25 + base + 0.014*p
        case .saturn: return -9 + base + 0.044*p - 2.6*b + 1.2*b*b
        case .uranus: return -7.15 + base + 0.001*p
        case .neptune: return -6.90 + base + 0.001*p
        }
    }

    /// Find crossings during the UTC day using topocentric altitude, standard 34′ horizon refraction,
    /// and the apparent semidiameter. No atmospheric or terrain measurements are assumed.
    public func riseSet(body: SolarSystemBody, observer: ObserverLocation, date: Date, heightMeters: Double = 0) throws -> SolarRiseSet {
        let jd = try JulianDateCalculator.julianDate(from: date)
        let start = floor(jd-0.5)+0.5
        let end = min(start+1, AstronomyConstants.supportedJulianDates.upperBound-1e-7)
        func altitude(_ jd: Double) throws -> Double {
            try Task.checkCancellation()
            let instant = try JulianDateCalculator.date(fromJulianDate: jd)
            let context = try ObservationContext(observer: observer,date: instant)
            guard let p = try calculate(bodies: [body],context: context,heightMeters: heightMeters).first else { throw AstronomyError.invalidVector }
            return p.horizontal.altitudeDegrees + 34.0/60 + (body == .sun || body == .moon ? p.angularDiameterDegrees/2 : 0)
        }
        var previousTime = start, previous = try altitude(start)
        var rise: Date?, set: Date?
        var minimum = previous, maximum = previous
        for i in 1...288 {
            let time = min(end,start+Double(i)/288)
            let current = try altitude(time)
            minimum = min(minimum,current); maximum = max(maximum,current)
            if (previous < 0) != (current < 0) {
                var lo = previousTime, hi = time
                for _ in 0..<15 {
                    let mid = (lo+hi)/2
                    if (try altitude(mid) < 0) == (previous < 0) { lo = mid } else { hi = mid }
                }
                let crossing = try JulianDateCalculator.date(fromJulianDate:(lo+hi)/2)
                if current >= 0, rise == nil { rise = crossing }
                if current < 0, set == nil { set = crossing }
            }
            previousTime = time; previous = current
        }
        return SolarRiseSet(rise:rise,set:set,aboveHorizonAllDay:minimum >= 0,belowHorizonAllDay:maximum < 0)
    }

    // Espenak & Meeus NASA eclipse ΔT polynomials. Future values are extrapolated.
    // https://eclipse.gsfc.nasa.gov/SEhelp/deltatpoly2004.html
    static func deltaT(year y: Double) -> Double {
        switch y {
        case ..<1920:
            let t = y-1900; return -2.79 + 1.494119*t - 0.0598939*t*t + 0.0061966*pow(t,3) - 0.000197*pow(t,4)
        case ..<1941:
            let t = y-1920; return 21.20 + 0.84493*t - 0.0761*t*t + 0.0020936*pow(t,3)
        case ..<1961:
            let t = y-1950; return 29.07 + 0.407*t - t*t/233 + pow(t,3)/2547
        case ..<1986:
            let t = y-1975; return 45.45 + 1.067*t - t*t/260 - pow(t,3)/718
        case ..<2005:
            let t = y-2000; return 63.86 + 0.3345*t - 0.060374*t*t + 0.0017275*pow(t,3) + 0.000651814*pow(t,4) + 0.00002373599*pow(t,5)
        case ..<2050:
            let t = y-2000; return 62.92 + 0.32217*t + 0.005589*t*t
        default: return -20 + 32*pow((y-1820)/100,2) - 0.5628*(2150-y)
        }
    }
}
