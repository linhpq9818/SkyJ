import Foundation
import AstronomyEngine

struct AstronomyEvent: Codable, Hashable, Identifiable, Sendable {
    enum Category: String, Codable, CaseIterable, Hashable, Sendable {
        case solar, lunar, planetary, seasonal, meteor, satellite, eclipse
        var title: String {
            switch self {
            case .solar: String(localized: "Sun and twilight")
            case .lunar: String(localized: "Moon")
            case .planetary: String(localized: "Planets")
            case .seasonal: String(localized: "Seasons")
            case .meteor: String(localized: "Meteor showers")
            case .satellite: String(localized: "Satellite passes")
            case .eclipse: String(localized: "Eclipses")
            }
        }
    }
    let key: String
    let title: String
    let date: Date
    let category: Category
    let target: ObservationTarget?
    let local: Bool
    let visible: Bool?
    var id: String { "\(key):\(Int(date.timeIntervalSince1970 / 60))" }
}
