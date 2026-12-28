import Foundation
import AstronomyEngine

struct EclipseCatalog: Sendable {
    struct Record: Decodable, Sendable {
        let key: String
        let kind: String
        let type: String
        let unix: Double
    }
    static func events(in interval: DateInterval, ephemeris: ObservationEphemeris) throws -> [AstronomyEvent] {
        guard let url = Bundle.main.url(forResource: "eclipses", withExtension: "json") else { return [] }
        let records = try JSONDecoder().decode([Record].self, from: Data(contentsOf: url))
        return try records.compactMap { record in
            let date = Date(timeIntervalSince1970: record.unix)
            guard interval.contains(date) else { return nil }
            let lunar = record.kind == "lunar"
            let title: String
            switch (record.kind,record.type) {
            case ("lunar","T"): title = String(localized: "Total lunar eclipse")
            case ("lunar","P"): title = String(localized: "Partial lunar eclipse")
            case ("lunar","N"): title = String(localized: "Penumbral lunar eclipse")
            case ("solar","T"): title = String(localized: "Total solar eclipse")
            case ("solar","A"): title = String(localized: "Annular solar eclipse")
            case ("solar","H"): title = String(localized: "Hybrid solar eclipse")
            default: title = String(localized: "Partial solar eclipse")
            }
            // Global greatest eclipse time. Lunar visibility here means Moon above geometric horizon at greatest eclipse.
            let visible: Bool?
            if lunar { visible = try ephemeris.position(.moon,at:date).horizontal.isAboveHorizon } else { visible = nil }
            return AstronomyEvent(key: record.key,title: title,date: date,category: .eclipse,target: .init(body: lunar ? .moon : .sun),local: false,visible: visible)
        }
    }
}
