import Foundation
import AstronomyEngine

/// All crossings are derived from the same topocentric solar-system ephemerides used by SkyMap.
struct AstronomyEventsEngine: Sendable {
    let observer: ObserverPreference
    private var ephemeris: ObservationEphemeris { ObservationEphemeris(observer: observer.location, height: observer.altitudeMeters ?? 0) }

    func events(in interval: DateInterval, includeDaily: Bool = true) throws -> [AstronomyEvent] {
        var results: [AstronomyEvent] = []
        if includeDaily {
            let step: TimeInterval = 600
            var date = interval.start
            var sun = try ephemeris.position(.sun, at: date)
            var moon = try ephemeris.position(.moon, at: date)
            let thresholds: [(Double, String, String, String)] = [
                (-6, "civil", String(localized: "Civil dawn"), String(localized: "Civil dusk")),
                (-12, "nautical", String(localized: "Nautical dawn"), String(localized: "Nautical dusk")),
                (-18, "astronomical", String(localized: "Astronomical dawn"), String(localized: "Astronomical dusk"))
            ]
            while date < interval.end {
                try Task.checkCancellation()
                let next = min(interval.end, date.addingTimeInterval(step))
                let nextSun = try ephemeris.position(.sun, at: next)
                let nextMoon = try ephemeris.position(.moon, at: next)
                for (body, old, new) in [(SolarSystemBody.sun, sun, nextSun), (.moon, moon, nextMoon)] {
                    // USNO standard apparent upper-limb horizon, 34 arcminutes refraction.
                    func value(_ p: SolarSystemPosition) -> Double { p.horizontal.altitudeDegrees + 34.0 / 60 + p.angularDiameterDegrees / 2 }
                    if let cross = try crossing(date, next, value(old), value(new), evaluate: { try value(ephemeris.position(body, at: $0)) }) {
                        let rise = value(new) >= 0
                        let title = body == .sun ? (rise ? String(localized: "Sunrise") : String(localized: "Sunset")) : (rise ? String(localized: "Moonrise") : String(localized: "Moonset"))
                        results.append(.init(key: body.rawValue + (rise ? ".rise" : ".set"), title: title, date: cross, category: body == .sun ? .solar : .lunar, target: .init(body: body), local: true, visible: true))
                    }
                }
                for (threshold, key, dawn, dusk) in thresholds {
                    if let cross = try crossing(date, next, sun.horizontal.altitudeDegrees-threshold, nextSun.horizontal.altitudeDegrees-threshold, evaluate: { try ephemeris.position(.sun, at: $0).horizontal.altitudeDegrees-threshold }) {
                        let rising = nextSun.horizontal.altitudeDegrees >= threshold
                        results.append(.init(key: key + (rising ? ".dawn" : ".dusk"), title: rising ? dawn : dusk, date: cross, category: .solar, target: .init(body: .sun), local: true, visible: true))
                    }
                }
                date = next; sun = nextSun; moon = nextMoon
            }
        }
        var date = interval.start
        var positions = try ephemeris.positions(at: date)
        let phases: [(Double, String, String)] = [(0, "new", String(localized: "New Moon")), (90, "first", String(localized: "First Quarter")), (180, "full", String(localized: "Full Moon")), (270, "last", String(localized: "Last Quarter"))]
        while date < interval.end {
            try Task.checkCancellation()
            let next = min(interval.end, date.addingTimeInterval(21600))
            let current = try ephemeris.positions(at: next)
            if let before = positions.first(where: { $0.body == .moon })?.lunarElongationDegrees, let after = current.first(where: { $0.body == .moon })?.lunarElongationDegrees {
                for (angle, key, title) in phases {
                    let a = signed(before-angle), b = signed(after-angle)
                    if abs(a-b) < 180, let cross = try crossing(date, next, a, b, evaluate: { instant in
                        guard let value = try ephemeris.position(.moon, at: instant).lunarElongationDegrees else { throw AstronomyError.invalidVector }
                        return signed(value-angle)
                    }) {
                        let moon = try ephemeris.position(.moon, at: cross)
                        results.append(.init(key: key, title: title, date: cross, category: .lunar, target: .init(body: .moon), local: false, visible: angle == 0 ? false : moon.horizontal.isAboveHorizon))
                    }
                }
            }
            date = next; positions = current
        }
        results += try meteorEvents(in: interval)
        results += try seasonalEvents(in: interval)
        results += try EclipseCatalog.events(in: interval, ephemeris: ephemeris)
        results += try planetaryEvents(in: interval)
        return results.sorted { $0.date < $1.date }
    }

    private func planetaryEvents(in interval: DateInterval) throws -> [AstronomyEvent] {
        let planets = SolarSystemBody.allCases.filter(\.isPlanet)
        func longitude(_ position: SolarSystemPosition) -> Double {
            let direction = CoordinateConverter.equatorialVector(position.equatorial)
            let centuries = (position.equatorial.frame.referenceJulianDate-2451545)/36525
            let obliquity = (23.43929111-0.013004167*centuries)*Double.pi/180
            return atan2(direction.y*cos(obliquity)+direction.z*sin(obliquity),direction.x)*180 / .pi
        }
        func index(_ body: SolarSystemBody, _ values: [SolarSystemPosition]) -> SolarSystemPosition? { values.first { $0.body == body } }
        func separation(_ a: SolarSystemPosition, _ b: SolarSystemPosition) -> Double {
            let av = CoordinateConverter.equatorialVector(a.equatorial), bv = CoordinateConverter.equatorialVector(b.equatorial)
            return acos(max(-1,min(1,av.x*bv.x+av.y*bv.y+av.z*bv.z)))*180 / .pi
        }
        let supported = AstronomyConstants.supportedJulianDates
        let earliest = Date(timeIntervalSince1970:(supported.lowerBound-2440587.5)*86400)
        let latest = Date(timeIntervalSince1970:(supported.upperBound-2440587.5)*86400-1)
        let paddedStart = max(earliest, interval.start.addingTimeInterval(-21600))
        let paddedEnd = min(latest, interval.end.addingTimeInterval(21600))
        var date = paddedStart
        var previous = try ephemeris.positions(at: date)
        var older: [SolarSystemPosition]?
        var olderDate = date
        var events: [AstronomyEvent] = []
        while date < paddedEnd {
            try Task.checkCancellation()
            let next = min(paddedEnd,date.addingTimeInterval(21600))
            let current = try ephemeris.positions(at: next)
            for (offset,body) in planets.enumerated() {
                guard let a = index(body,previous), let b = index(body,current) else { continue }
                for other in [.sun] + Array(planets.dropFirst(offset+1)) {
                    guard let c = index(other,previous), let d = index(other,current) else { continue }
                    for angle in other == .sun && body != .mercury && body != .venus ? [0.0,180.0] : [0.0] {
                        let x = signed(longitude(a)-longitude(c)-angle), y = signed(longitude(b)-longitude(d)-angle)
                        guard abs(x-y) < 180,
                              let instant = try crossing(date,next,x,y,evaluate: { time in
                                let first = try ephemeris.position(body,at:time), second = try ephemeris.position(other,at:time)
                                return signed(longitude(first)-longitude(second)-angle)
                              }) else { continue }
                        let first = try ephemeris.position(body,at:instant), sun = try ephemeris.position(.sun,at:instant)
                        let secondAbove: Bool
                        if other == .sun { secondAbove = true } else { secondAbove = try ephemeris.position(other, at: instant).horizontal.isAboveHorizon }
                        let title = angle == 180 ? String(localized: "\(body.localizedName) opposition") : String(localized: "\(body.localizedName) – \(other.localizedName) conjunction")
                        events.append(.init(key: body.rawValue+"."+other.rawValue+"."+String(angle),title:title,date:instant,category:.planetary,target:.init(body:body),local:false,visible:first.horizontal.isAboveHorizon && secondAbove && sun.horizontal.altitudeDegrees < -6))
                    }
                }
                if body == .mercury || body == .venus, let older, let old = index(body,older), let oldSun = index(.sun,older),
                   let previousSun = index(.sun,previous), let currentSun = index(.sun,current) {
                    let middle = separation(a,previousSun)
                    if middle > separation(old,oldSun) && middle >= separation(b,currentSun) {
                        var low = olderDate, high = next
                        // Ternary search for maximum geocentric angular elongation.
                        for _ in 0..<18 {
                            let duration = high.timeIntervalSince(low)
                            let left = low.addingTimeInterval(duration/3), right = high.addingTimeInterval(-duration/3)
                            let l = try separation(ephemeris.position(body,at:left),ephemeris.position(.sun,at:left))
                            let r = try separation(ephemeris.position(body,at:right),ephemeris.position(.sun,at:right))
                            if l < r { low = left } else { high = right }
                        }
                        let instant = low.addingTimeInterval(high.timeIntervalSince(low)/2)
                        let first = try ephemeris.position(body,at:instant), sun = try ephemeris.position(.sun,at:instant)
                        let east = signed(longitude(first)-longitude(sun)) > 0
                        let title = east ? String(localized: "\(body.localizedName) greatest eastern elongation") : String(localized: "\(body.localizedName) greatest western elongation")
                        events.append(.init(key: body.rawValue+".elongation",title:title,date:instant,category:.planetary,target:.init(body:body),local:false,visible:first.horizontal.isAboveHorizon && sun.horizontal.altitudeDegrees < -6))
                    }
                }
            }
            older = previous; olderDate = date; date = next; previous = current
        }
        return events.filter { interval.contains($0.date) }
    }

    func meteorEvents(in interval: DateInterval) throws -> [AstronomyEvent] {
        let candidates = MeteorShower.all.map { ($0.solarLongitude, "meteor." + $0.id, $0.name, $0.target) }
        return try solarEvents(in: interval, candidates: candidates, category: .meteor, j2000: true)
    }
    private func seasonalEvents(in interval: DateInterval) throws -> [AstronomyEvent] {
        let candidates: [(Double, String, String, ObservationTarget?)] = [
            (0, "marchEquinox", String(localized: "March equinox"), .init(body: .sun)),
            (90, "juneSolstice", String(localized: "June solstice"), .init(body: .sun)),
            (180, "septemberEquinox", String(localized: "September equinox"), .init(body: .sun)),
            (270, "decemberSolstice", String(localized: "December solstice"), .init(body: .sun))
        ]
        return try solarEvents(in: interval, candidates: candidates, category: .seasonal, j2000: false)
    }
    private func solarEvents(in interval: DateInterval, candidates: [(Double, String, String, ObservationTarget?)], category: AstronomyEvent.Category, j2000: Bool) throws -> [AstronomyEvent] {
        var date = interval.start
        var previous = try ephemeris.solarLongitude(at: date, j2000: j2000)
        var events: [AstronomyEvent] = []
        while date < interval.end {
            try Task.checkCancellation()
            let next = min(interval.end,date.addingTimeInterval(86400))
            let longitude = try ephemeris.solarLongitude(at: next, j2000: j2000)
            for (angle, key, title, target) in candidates {
                let a = signed(previous-angle), b = signed(longitude-angle)
                if abs(a-b) < 180, let instant = try crossing(date, next, a, b, evaluate: { try signed(ephemeris.solarLongitude(at: $0, j2000: j2000)-angle) }) {
                    var visible: Bool?
                    if category == .meteor, let coordinate = target?.coordinate {
                        let sample = try ephemeris.sample(at: instant, coordinate: coordinate, body: nil)
                        visible = sample.altitude > 0 && sample.solarAltitude < -12
                    }
                    events.append(.init(key: key, title: title, date: instant, category: category, target: target, local: false, visible: visible))
                }
            }
            date = next; previous = longitude
        }
        return events.sorted { $0.date < $1.date }
    }

    private func signed(_ degrees: Double) -> Double {
        let result = (degrees + 180).truncatingRemainder(dividingBy: 360)
        return (result < 0 ? result + 360 : result) - 180
    }

    private func crossing(_ start: Date, _ end: Date, _ a: Double, _ b: Double, evaluate: (Date) throws -> Double) throws -> Date? {
        guard (a < 0) != (b < 0) else { return nil }
        var low = start, high = end
        while high.timeIntervalSince(low) > 20 {
            try Task.checkCancellation()
            let middle = low.addingTimeInterval(high.timeIntervalSince(low)/2)
            let value = try evaluate(middle)
            if (value < 0) == (a < 0) { low = middle } else { high = middle }
        }
        return low.addingTimeInterval(high.timeIntervalSince(low)/2)
    }
}
