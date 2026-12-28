import Foundation
import AstronomyEngine

/// Peak radiant and J2000 solar longitude from IMO 2026 Calendar Table 5.
/// Derived daily radiants use Table 6 when two samples bracket the date.
struct MeteorShower: Identifiable, Sendable {
    let id: String
    let name: String
    let start: (Int, Int)
    let end: (Int, Int)
    let solarLongitude: Double
    let ra: Double
    let dec: Double
    let zhr: Int?
    let parent: String?
    var target: ObservationTarget? {
        guard let coordinate = try? EquatorialCoordinate(rightAscensionHours: ra/15, declinationDegrees: dec) else { return nil }
        return ObservationTarget(id: "meteor:" + id, name: name, kind: .meteor, coordinate: coordinate)
    }
    func active(at date: Date) -> Bool {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = .gmt
        let components = calendar.dateComponents([.month,.day], from: date)
        guard let month = components.month, let day = components.day else { return false }
        let value = month*100+day, a = start.0*100+start.1, b = end.0*100+end.1
        return a <= b ? (a...b).contains(value) : value >= a || value <= b
    }
    /// Date-based interpolation of the published Table 6 radiants. Outside covered dates,
    /// the published peak radiant is returned as an approximate reference.
    func target(at date: Date) -> ObservationTarget? {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = .gmt
        let components = calendar.dateComponents([.month,.day,.hour,.minute], from: date)
        guard let month = components.month, let day = components.day,
              let samples = Self.drift[id] else { return target }
        func ordinal(_ month: Int, _ day: Int) -> Double {
            guard let date = calendar.date(from: DateComponents(year: 2001,month:month,day:day)),
                  let ordinal = calendar.ordinality(of: .day, in: .year, for: date) else { return 0 }
            return Double(ordinal)
        }
        let current = ordinal(month,day) + Double(components.hour ?? 0)/24 + Double(components.minute ?? 0)/1440
        var dated = samples.map { (ordinal($0.0,$0.1),$0.2,$0.3) }
        if start.0 > end.0 {
            dated = dated.map { ($0.0 < 180 ? $0.0+365 : $0.0, $0.1,$0.2) }
        }
        dated.sort { $0.0 < $1.0 }
        let instant = start.0 > end.0 && current < 180 ? current+365 : current
        for (a,b) in zip(dated,dated.dropFirst()) where a.0 <= instant && instant <= b.0 {
            let fraction = (instant-a.0)/(b.0-a.0)
            var delta = b.1-a.1
            if delta > 180 { delta -= 360 }; if delta < -180 { delta += 360 }
            if let coordinate = try? EquatorialCoordinate(rightAscensionHours: (a.1+fraction*delta)/15, declinationDegrees: a.2+fraction*(b.2-a.2)) {
                return .init(id: "meteor:"+id, name: name, kind: .meteor, coordinate: coordinate)
            }
        }
        return target
    }
    private static let drift: [String: [(Int,Int,Double,Double)]] = [
        "QUA": [(12,30,226,50),(12,31,228,50),(1,5,231,49),(1,10,234,48)],
        "LYR": [(4,15,263,34),(4,20,269,34),(4,25,274,34),(4,30,279,34)],
        "ETA": [(4,20,323,-7),(4,25,328,-5),(4,30,332,-3),(5,5,337,-1),(5,10,341,1),(5,15,345,3),(5,20,349,5),(5,25,353,7)],
        "SDA": [(7,10,325,-19),(7,15,329,-19),(7,20,333,-18),(7,25,337,-17),(7,30,340,-16),(8,5,345,-14),(8,10,349,-13),(8,15,352,-12),(8,20,356,-11)],
        "CAP": [(7,5,285,-16),(7,10,289,-15),(7,15,294,-14),(7,20,299,-12),(7,25,303,-11),(7,30,307,-10),(8,5,313,-8),(8,10,318,-6)],
        "PER": [(7,15,6,50),(7,20,11,52),(7,25,22,53),(7,30,29,54),(8,5,37,56),(8,10,45,57),(8,15,51,58),(8,20,57,58),(8,25,63,58)],
        "ORI": [(10,5,85,14),(10,10,88,15),(10,15,91,15),(10,20,94,16),(10,25,98,16),(10,30,101,16),(11,5,105,17)],
        "LEO": [(11,10,147,24),(11,15,150,23),(11,20,153,21),(11,25,156,20),(11,30,159,19)],
        "GEM": [(12,5,103,33),(12,10,108,33),(12,15,113,33),(12,20,118,32)],
        "URS": [(12,20,217,76),(12,25,217,74)]
    ]
    static let all: [MeteorShower] = [
        .init(id: "QUA", name: String(localized: "Quadrantids"), start: (12,28), end: (1,12), solarLongitude: 283.15, ra: 230, dec: 49, zhr: 80, parent: String(localized: "Candidate: 2003 EH1")),
        .init(id: "LYR", name: String(localized: "Lyrids"), start: (4,14), end: (4,30), solarLongitude: 32.32, ra: 271, dec: 34, zhr: 18, parent: "C/1861 G1 (Thatcher)"),
        .init(id: "ETA", name: String(localized: "Eta Aquariids"), start: (4,19), end: (5,28), solarLongitude: 45.5, ra: 338, dec: -1, zhr: 50, parent: "1P/Halley"),
        .init(id: "SDA", name: String(localized: "Southern Delta Aquariids"), start: (7,12), end: (8,23), solarLongitude: 128, ra: 340, dec: -16, zhr: 25, parent: nil),
        .init(id: "CAP", name: String(localized: "Alpha Capricornids"), start: (7,3), end: (8,15), solarLongitude: 128, ra: 307, dec: -10, zhr: 5, parent: "169P/NEAT"),
        .init(id: "PER", name: String(localized: "Perseids"), start: (7,17), end: (8,24), solarLongitude: 140, ra: 48, dec: 58, zhr: 100, parent: "109P/Swift–Tuttle"),
        .init(id: "DRA", name: String(localized: "Draconids"), start: (10,6), end: (10,10), solarLongitude: 195.4, ra: 262, dec: 54, zhr: 5, parent: "21P/Giacobini–Zinner"),
        .init(id: "ORI", name: String(localized: "Orionids"), start: (10,2), end: (11,7), solarLongitude: 208, ra: 95, dec: 16, zhr: 20, parent: "1P/Halley"),
        .init(id: "STA", name: String(localized: "Southern Taurids"), start: (9,20), end: (11,20), solarLongitude: 223, ra: 52, dec: 15, zhr: 7, parent: "2P/Encke complex"),
        .init(id: "NTA", name: String(localized: "Northern Taurids"), start: (10,20), end: (12,10), solarLongitude: 230, ra: 58, dec: 22, zhr: 5, parent: "2P/Encke complex"),
        .init(id: "LEO", name: String(localized: "Leonids"), start: (11,6), end: (11,30), solarLongitude: 235.27, ra: 152, dec: 22, zhr: 15, parent: "55P/Tempel–Tuttle"),
        .init(id: "GEM", name: String(localized: "Geminids"), start: (12,4), end: (12,20), solarLongitude: 262.2, ra: 112, dec: 33, zhr: 150, parent: "3200 Phaethon"),
        .init(id: "URS", name: String(localized: "Ursids"), start: (12,17), end: (12,26), solarLongitude: 270.7, ra: 217, dec: 76, zhr: 10, parent: "8P/Tuttle")
    ]
    static let source = "IMO 2026 Meteor Shower Calendar, Tables 5–6 · https://www.imo.net/files/meteor-shower/cal2026.pdf"
}
