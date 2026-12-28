import Foundation
import AstronomyEngine
import simd

struct LunarApsis: Sendable, Identifiable {
    var id: Date { position.date }
    let position: SolarSystemPosition
    let apogee: Bool
}

struct VisibilityReport: Sendable {
    let samples: [ObservationEphemeris.Sample]
    let aboveHorizon: [DateInterval]
    let darkness: [DateInterval]
    let recommended: [DateInterval]
    var maximum: ObservationEphemeris.Sample? { samples.max { $0.altitude < $1.altitude } }
}

actor ObservationPlanner {
    func report(target: ObservationTarget, observer: ObserverPreference, day: DateInterval, satellite: SatelliteOrbit? = nil, smallBody: SmallBodyOrbit? = nil) throws -> VisibilityReport {
        let ephemeris = ObservationEphemeris(observer: observer.location, height: observer.altitudeMeters ?? 0)
        var samples: [ObservationEphemeris.Sample] = []
        var date = day.start
        while true {
            try Task.checkCancellation()
            if let satellite {
                let position = try satellite.position(at: date, observer: observer.location, heightMeters: observer.altitudeMeters ?? 0)
                samples.append(try ephemeris.sample(at: date, localDirection: position.direction))
            } else if let smallBody {
                let context = try AstronomyEngine().makeObservationContext(observer: observer.location, date: date)
                let position = try smallBody.position(context: context, heightMeters: observer.altitudeMeters ?? 0)
                samples.append(try ephemeris.sample(at: date, localDirection: position.direction))
            } else {
                let coordinate = target.kind == .meteor ? (MeteorShower.all.first(where: { "meteor:"+$0.id == target.id })?.target(at: date)?.coordinate ?? target.coordinate) : target.coordinate
                samples.append(try ephemeris.sample(at: date, coordinate: coordinate, body: target.body))
            }
            if date == day.end { break }
            date = min(day.end, date.addingTimeInterval(satellite == nil ? 600 : 30))
        }
        // Linear interpolation of threshold crossings between ten-minute samples.
        func windows(_ threshold: (ObservationEphemeris.Sample) -> Double) -> [DateInterval] {
            guard let first = samples.first, let last = samples.last else { return [] }
            var start: Date? = threshold(first) >= 0 ? first.date : nil
            var intervals: [DateInterval] = []
            for (a,b) in zip(samples, samples.dropFirst()) {
                let x = threshold(a), y = threshold(b)
                guard (x >= 0) != (y >= 0) else { continue }
                let crossing = a.date.addingTimeInterval(b.date.timeIntervalSince(a.date) * x / (x-y))
                if y >= 0 { start = crossing }
                else if let begin = start { intervals.append(DateInterval(start: begin, end: crossing)); start = nil }
            }
            if let start { intervals.append(DateInterval(start: start, end: last.date)) }
            return intervals
        }
        return VisibilityReport(samples: samples, aboveHorizon: windows { $0.altitude },
            darkness: windows { -18 - $0.solarAltitude },
            recommended: windows { sample in
                let dark = target.body == .sun ? 90 : -18-sample.solarAltitude
                let interference = target.kind == .deepSky && sample.moonAltitude > 0 ? sample.moonIllumination * max(0,1-sample.moonSeparationDegrees/90) : 0
                return min(sample.altitude - 20, dark, 0.6-interference)
            })
    }

    func rank(targets: [ObservationTarget], observer: ObserverPreference, date: Date) throws -> [(ObservationTarget,Double)] {
        let context = try AstronomyEngine().makeObservationContext(observer: observer.location,date:date)
        let positions = try SolarSystemCalculator().positions(context: context,heightMeters: observer.altitudeMeters ?? 0)
        let moon = positions.first { $0.body == .moon }
        var ranked: [(ObservationTarget,Double,Double)] = []
        for target in targets {
            try Task.checkCancellation()
            let direction: SIMD3<Double>
            let magnitude: Double
            if let body = target.body, let position = positions.first(where: { $0.body == body }) {
                direction = position.direction; magnitude = position.apparentMagnitude ?? 0
            } else if let coordinate = target.coordinate {
                direction = try AstronomyEngine().observe(coordinate: coordinate,context:context).direction
                magnitude = target.magnitude ?? 0
            } else { continue }
            let altitude = asin(max(-1,min(1,direction.z)))*180 / .pi
            let minimum = target.kind == .solarSystem ? 0.0 : target.kind == .star ? 10.0 : 20.0
            guard altitude >= minimum else { continue }
            let separation = moon.map { acos(max(-1,min(1,simd_dot(direction,$0.direction))))*180 / .pi } ?? 180
            let interference = moon.map { $0.horizontal.isAboveHorizon ? $0.illuminatedFraction*max(0,1-separation/90) : 0 } ?? 0
            let score = altitude - 3*magnitude - interference*(target.kind == .deepSky ? 35 : 12)
            ranked.append((target,altitude,score))
        }
        return ranked.sorted { $0.2 > $1.2 }.map { ($0.0,$0.1) }
    }
    func meteorEvents(observer: ObserverPreference, interval: DateInterval) throws -> [AstronomyEvent] {
        try AstronomyEventsEngine(observer: observer).meteorEvents(in: interval)
    }

    func calendar(observer: ObserverPreference, interval: DateInterval, includeDaily: Bool) throws -> [AstronomyEvent] {
        try AstronomyEventsEngine(observer: observer).events(in: interval, includeDaily: includeDaily)
    }

    func lunarApsides(observer: ObserverPreference, interval: DateInterval) throws -> [LunarApsis] {
        let ephemeris = ObservationEphemeris(observer: observer.location, height: observer.altitudeMeters ?? 0)
        var date = interval.start.addingTimeInterval(-21600)
        var a = try ephemeris.position(.moon, at: date)
        date = date.addingTimeInterval(21600)
        var b = try ephemeris.position(.moon, at: date)
        var results: [LunarApsis] = []
        while date < interval.end {
            try Task.checkCancellation()
            let c = try ephemeris.position(.moon, at: date.addingTimeInterval(21600))
            let maximum = b.earthDistanceKilometers > a.earthDistanceKilometers && b.earthDistanceKilometers >= c.earthDistanceKilometers
            let minimum = b.earthDistanceKilometers < a.earthDistanceKilometers && b.earthDistanceKilometers <= c.earthDistanceKilometers
            if maximum || minimum {
                var left = a.date, right = c.date
                for _ in 0..<18 {
                    let duration = right.timeIntervalSince(left)
                    let l = left.addingTimeInterval(duration/3), r = right.addingTimeInterval(-duration/3)
                    let lv = try ephemeris.position(.moon, at: l).earthDistanceKilometers
                    let rv = try ephemeris.position(.moon, at: r).earthDistanceKilometers
                    if (lv < rv) == maximum { left = l } else { right = r }
                }
                let instant = left.addingTimeInterval(right.timeIntervalSince(left)/2)
                if interval.contains(instant) { results.append(.init(position: try ephemeris.position(.moon, at: instant), apogee: maximum)) }
            }
            a = b; b = c; date = c.date
        }
        return results
    }

    func moonDays(observer: ObserverPreference, interval: DateInterval, zone: TimeZone) throws -> [SolarSystemPosition] {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = zone
        let ephemeris = ObservationEphemeris(observer: observer.location, height: observer.altitudeMeters ?? 0)
        var date = calendar.startOfDay(for: interval.start)
        var rows: [SolarSystemPosition] = []
        while date < interval.end {
            try Task.checkCancellation()
            let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: date) ?? date
            rows.append(try ephemeris.position(.moon, at: noon))
            guard let next = calendar.date(byAdding: .day, value: 1, to: date), next > date else { break }
            date = next
        }
        return rows
    }
}
