import Foundation
import AstronomyEngine

enum ObserverSource: String, Codable, Sendable {
    case defaultLocation
    case manual
    case device
    case deviceReducedAccuracy
}

struct ObserverPreference: Codable, Equatable, Sendable {
    let location: ObserverLocation
    let source: ObserverSource
    var name: String? = nil
    var altitudeMeters: Double? = nil
    var horizontalAccuracyMeters: Double? = nil
    var timestamp: Date? = nil
    var timeZoneIdentifier: String? = nil

    static let initial = ObserverPreference(location: .greenwich, source: .defaultLocation)
}

struct AppPreferences: Codable, Equatable, Sendable {
    var observer: ObserverPreference
    var showsDecorativeStars: Bool
    var display: SkyDisplayPreferences? = nil
    var automaticLocation: Bool? = nil
    var lastDeviceObserver: ObserverPreference? = nil
    var lastManualObserver: ObserverPreference? = nil
    var headingOffset: Double? = nil
    var opticalProfileID: UUID? = nil

    static let initial = AppPreferences(observer: .initial, showsDecorativeStars: true)
}

struct SkyDisplayPreferences: Codable, Equatable, Sendable {
    var labels = true
    var sun: Bool? = nil
    var moon: Bool? = nil
    var planets: Bool? = nil
    var solarLabels: Bool? = nil
    var planetGlow: Bool? = nil
    var constellations: Bool? = nil
    var stars: Bool? = nil
    var constellationNames: Bool? = nil
    var artwork: Bool? = nil
    var cinematicEffects: Bool? = nil
    var boundaries: Bool? = nil
    var constellationOpacity: Double? = nil
    var artworkOpacity: Double? = nil
    var horizon = true
    var cardinals = true
    var below = false
    var brightness = 1.0
    var magnitude = 25.0
    var pointingInfo: Bool? = nil
    var milkyWay: Bool? = nil
    var atmosphere: Bool? = nil
    var extinction: Double? = nil
    var lightPollution: Double? = nil
    var refraction: Bool? = nil
    var equatorialGrid: Bool? = nil
    var horizontalGrid: Bool? = nil
    var ecliptic: Bool? = nil
    var celestialEquator: Bool? = nil
    var meridian: Bool? = nil
    var nightVision: Bool? = nil
    var deepSky: Bool? = nil
    var meteors: Bool? = nil
}
