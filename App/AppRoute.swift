import Foundation

/// The sky map is the root of the navigation stack.
enum AppRoute: Hashable, Sendable {
    case search
    case settings
    case observations
}

enum AppSheet: String, Identifiable, Sendable {
    case manualLocation
    case starDetails
    case deepSkyDetails
    case satelliteDetails
    case smallBodyDetails
    case meteorDetails
    case constellationDetails
    case solarSystemDetails

    var id: String { rawValue }
}

enum AppFullScreenCover: String, Identifiable, Sendable {
    case about

    var id: String { rawValue }
}
