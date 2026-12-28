import Foundation
import AstronomyEngine

struct DeepSkyObject: Identifiable, Hashable, Sendable {
    let id: String
    let name: String?
    let classification: String
    let ra: Double
    let dec: Double
    let constellation: String
    let magnitude: Double?
    let major: Double?
    let minor: Double?
    let messier: String?
    var distanceLightYears: Double? = nil
    var title: String {
        let identifier = messier.map { "M \($0) · \(id)" } ?? id
        return name.map { "\($0) · \(identifier)" } ?? identifier
    }
    var coordinate: EquatorialCoordinate? {
        try? EquatorialCoordinate(rightAscensionHours: ra / 15, declinationDegrees: dec)
    }
    var typeName: String {
        switch classification {
        case "G": String(localized: "Galaxy")
        case "GPair", "GTrpl", "GGroup": String(localized: "Galaxy group")
        case "OCl": String(localized: "Open cluster")
        case "GCl": String(localized: "Globular cluster")
        case "PN": String(localized: "Planetary nebula")
        case "SNR": String(localized: "Supernova remnant")
        case "EmN", "HII": String(localized: "Emission nebula")
        case "RfN": String(localized: "Reflection nebula")
        case "Neb": String(localized: "Nebula")
        case "**": String(localized: "Double star")
        case "Other": String(localized: "Asterism")
        case "Cl+N": String(localized: "Cluster with nebula")
        case "DrkN": String(localized: "Dark nebula")
        default: classification
        }
    }
}
