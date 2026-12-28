import Foundation

struct SkyMapState: Equatable, Sendable {
    var preferences: AppPreferences
    var currentDate: Date
    var preferencesError: PreferencesRepositoryError?

    var observer: ObserverPreference { preferences.observer }
    var showsDecorativeStars: Bool { preferences.showsDecorativeStars }
}

enum ManualLocationError: Error, Equatable, Sendable {
    case invalidCoordinates
    case persistence(PreferencesRepositoryError)
}
