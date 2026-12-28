import Foundation

/// Preferences are small, local values. Only this repository knows their storage keys.
@MainActor
final class UserDefaultsPreferencesRepository: AppPreferencesRepositoryProtocol {
    private let defaults: UserDefaults
    private let key = "skyexplorer.preferences.v1"
    private let legacyObserverKey = "observer.preference.v1"

    init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    func load() throws(PreferencesRepositoryError) -> AppPreferences? {
        do {
            if let data = defaults.data(forKey: key) {
                return try JSONDecoder().decode(AppPreferences.self, from: data)
            }
            // Preserve observer coordinates saved by the earlier prototype.
            if let data = defaults.data(forKey: legacyObserverKey) {
                let observer = try JSONDecoder().decode(ObserverPreference.self, from: data)
                return AppPreferences(observer: observer, showsDecorativeStars: true)
            }
            return nil
        } catch {
            throw .invalidData
        }
    }

    func save(_ preferences: AppPreferences) throws(PreferencesRepositoryError) {
        do {
            let data = try JSONEncoder().encode(preferences)
            defaults.set(data, forKey: key)
        } catch {
            throw .unableToSave
        }
    }
}
