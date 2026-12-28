import Foundation

@MainActor
final class MemoryPreferencesRepository: AppPreferencesRepositoryProtocol {
    private(set) var savedPreferences: AppPreferences?
    var loadError: PreferencesRepositoryError?
    var saveError: PreferencesRepositoryError?

    init(preferences: AppPreferences? = nil) {
        savedPreferences = preferences
    }

    func load() throws(PreferencesRepositoryError) -> AppPreferences? {
        if let loadError { throw loadError }
        return savedPreferences
    }

    func save(_ preferences: AppPreferences) throws(PreferencesRepositoryError) {
        if let saveError { throw saveError }
        savedPreferences = preferences
    }
}
