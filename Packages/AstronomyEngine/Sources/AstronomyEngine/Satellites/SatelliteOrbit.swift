import Foundation
import CSGP4
import simd

public struct SatelliteOrbit: Codable, Hashable, Identifiable, Sendable {
    public let id: Int
    public let name: String
    public let epoch: Date
    public let meanMotion: Double
    public let eccentricity: Double
    public let inclination: Double
    public let raan: Double
    public let argumentOfPerigee: Double
    public let meanAnomaly: Double
    public let bstar: Double
    public let ndot: Double
    public let nddot: Double

    public init(id: Int, name: String, epoch: Date, meanMotion: Double, eccentricity: Double,
                inclination: Double, raan: Double, argumentOfPerigee: Double, meanAnomaly: Double,
                bstar: Double, ndot: Double, nddot: Double) {
        self.id = id; self.name = name; self.epoch = epoch; self.meanMotion = meanMotion
        self.eccentricity = eccentricity; self.inclination = inclination; self.raan = raan
        self.argumentOfPerigee = argumentOfPerigee; self.meanAnomaly = meanAnomaly
        self.bstar = bstar; self.ndot = ndot; self.nddot = nddot
    }
    public var valid: Bool {
        id > 0 && !name.isEmpty && epoch.timeIntervalSince1970.isFinite &&
        [meanMotion, eccentricity, inclination, raan, argumentOfPerigee, meanAnomaly, bstar, ndot, nddot].allSatisfy(\.isFinite) &&
        (0...20).contains(meanMotion) && meanMotion > 0 && (0..<1).contains(eccentricity) && (0...180).contains(inclination)
    }
    public func ageDays(at date: Date) -> Double { abs(date.timeIntervalSince(epoch)) / 86400 }
    public func position(at date: Date, observer: ObserverLocation, heightMeters: Double = 0, lightingOnlyAboveHorizon: Bool = false) throws -> SatellitePosition {
        guard valid, ageDays(at: date) <= 7 else { throw SatelliteError.stale }
        let jd = try JulianDateCalculator.julianDate(from: epoch)
        var x = 0.0, y = 0.0, z = 0.0
        let status = String(id).withCString {
            sky_sgp4($0, jd, bstar, ndot, nddot, eccentricity, argumentOfPerigee, inclination, meanAnomaly, meanMotion, raan,
                     date.timeIntervalSince(epoch) / 60, &x, &y, &z)
        }
        guard status == 0, [x,y,z].allSatisfy(\.isFinite) else { throw SatelliteError.propagation }
        let context = try ObservationContext(observer: observer, date: date)
        // TEME -> PEF using GMST. Polar motion and UT1-UTC corrections are omitted.
        let gmst = context.greenwichMeanSiderealTime.radians
        let earthFixed = SIMD3(cos(gmst)*x+sin(gmst)*y, -sin(gmst)*x+cos(gmst)*y, z)
        let lat = context.latitudeRadians, lon = observer.longitude * .pi / 180
        let eccentricitySquared = 0.00669437999014
        let n = 6378.137 / sqrt(1-eccentricitySquared*sin(lat)*sin(lat))
        let h = heightMeters/1000
        let site = SIMD3((n+h)*cos(lat)*cos(lon), (n+h)*cos(lat)*sin(lon), (n*(1-eccentricitySquared)+h)*sin(lat))
        let delta = earthFixed-site
        let enu = SIMD3(-sin(lon)*delta.x+cos(lon)*delta.y,
                        -sin(lat)*cos(lon)*delta.x-sin(lat)*sin(lon)*delta.y+cos(lat)*delta.z,
                        cos(lat)*cos(lon)*delta.x+cos(lat)*sin(lon)*delta.y+sin(lat)*delta.z)
        let distance = simd_length(enu)
        guard distance > 0 else { throw SatelliteError.propagation }
        let direction = enu/distance
        let horizontal = CoordinateConverter.horizontalCoordinate(fromUnitDirection: direction)
        if lightingOnlyAboveHorizon && horizontal.altitudeDegrees < 0 { return SatellitePosition(date:date,altitude:horizontal.altitudeDegrees,azimuth:horizontal.azimuthDegrees,distance:distance,direction:direction,illuminated:false,darkSky:false) }
        let sun = try SolarSystemCalculator().position(body: .sun, context: context, heightMeters: heightMeters)
        let sunDirection = CoordinateConverter.equatorialVector(sun.equatorial)
        let ecefSun = SIMD3(cos(gmst)*sunDirection.x+sin(gmst)*sunDirection.y,
                           -sin(gmst)*sunDirection.x+cos(gmst)*sunDirection.y, sunDirection.z)
        let along = simd_dot(earthFixed, ecefSun)
        // Approximate cylindrical Earth shadow. Penumbra and ellipsoidal shadow are omitted.
        let illuminated = along >= 0 || simd_length(earthFixed-along*ecefSun) > 6378.137
        return SatellitePosition(date: date, altitude: horizontal.altitudeDegrees, azimuth: horizontal.azimuthDegrees,
                                 distance: distance, direction: direction, illuminated: illuminated,
                                 darkSky: sun.horizontal.altitudeDegrees < -6)
    }
}

public enum SatelliteError: Error { case stale, propagation, invalidCatalog }
public struct SatellitePosition: Sendable {
    public let date: Date
    public let altitude: Double
    public let azimuth: Double?
    public let distance: Double
    public let direction: SIMD3<Double>
    public let illuminated: Bool
    public let darkSky: Bool
    public var potentiallyVisible: Bool { altitude > 0 && illuminated && darkSky }
}
public struct SatellitePass: Identifiable, Sendable {
    public var id: Date { rise }
    public let rise: Date
    public let set: Date
    public let maximum: SatellitePosition
    public let potentiallyVisible: Bool
    public let beginsBeforeInterval: Bool
    public let endsAfterInterval: Bool
}
public extension SatelliteOrbit {
    func passes(observer: ObserverLocation, heightMeters: Double, interval: DateInterval) throws -> [SatellitePass] {
        var passes: [SatellitePass] = []
        var date = interval.start
        var position = try self.position(at: date, observer: observer, heightMeters: heightMeters, lightingOnlyAboveHorizon: true)
        var rise: Date? = position.altitude >= 0 ? date : nil
        var maximum = position
        var visible = position.potentiallyVisible
        var beganEarlier = rise != nil
        func crossing(_ a: SatellitePosition, _ b: SatellitePosition) throws -> Date {
            var left = a.date, right = b.date
            while right.timeIntervalSince(left) > 1 {
                let mid = left.addingTimeInterval(right.timeIntervalSince(left)/2)
                let sample = try self.position(at: mid, observer: observer, heightMeters: heightMeters, lightingOnlyAboveHorizon: true)
                if (sample.altitude >= 0) == (a.altitude >= 0) { left = mid } else { right = mid }
            }
            return left.addingTimeInterval(right.timeIntervalSince(left)/2)
        }
        func refineMaximum(_ sampled: SatellitePosition, start: Date, end: Date) throws -> SatellitePosition {
            var left = max(start,sampled.date.addingTimeInterval(-30))
            var right = min(end,sampled.date.addingTimeInterval(30))
            guard right > left else { return sampled }
            for _ in 0..<10 {
                let duration = right.timeIntervalSince(left)
                let a = left.addingTimeInterval(duration/3), b = right.addingTimeInterval(-duration/3)
                let first = try self.position(at:a,observer:observer,heightMeters:heightMeters,lightingOnlyAboveHorizon:true)
                let second = try self.position(at:b,observer:observer,heightMeters:heightMeters,lightingOnlyAboveHorizon:true)
                if first.altitude < second.altitude { left = a } else { right = b }
            }
            let refined = try self.position(at:left.addingTimeInterval(right.timeIntervalSince(left)/2),observer:observer,heightMeters:heightMeters,lightingOnlyAboveHorizon:true)
            return refined.altitude > sampled.altitude ? refined : sampled
        }
        while date < interval.end {
            try Task.checkCancellation()
            let next = min(interval.end, date.addingTimeInterval(30))
            let sample = try self.position(at: next, observer: observer, heightMeters: heightMeters, lightingOnlyAboveHorizon: true)
            if sample.altitude >= 0 {
                if rise == nil { rise = try crossing(position, sample); maximum = sample; visible = false; beganEarlier = false }
                if sample.altitude > maximum.altitude { maximum = sample }
                visible = visible || sample.potentiallyVisible
            } else if let start = rise {
                let end = try crossing(position, sample)
                passes.append(SatellitePass(rise: start, set: end, maximum: try refineMaximum(maximum,start:start,end:end), potentiallyVisible: visible, beginsBeforeInterval: beganEarlier, endsAfterInterval: false))
                rise = nil
            }
            date = next; position = sample
        }
        if let start = rise, interval.end > start {
            passes.append(SatellitePass(rise: start, set: interval.end, maximum: try refineMaximum(maximum,start:start,end:interval.end), potentiallyVisible: visible, beginsBeforeInterval: beganEarlier, endsAfterInterval: true))
        }
        return passes
    }
}
