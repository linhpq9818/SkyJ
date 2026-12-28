import Foundation

enum PreferencesRepositoryError: Error, Equatable, Sendable {
    case invalidData
    case unableToSave
}

@MainActor
protocol AppPreferencesRepositoryProtocol: AnyObject {
    func load() throws(PreferencesRepositoryError) -> AppPreferences?
    func save(_ preferences: AppPreferences) throws(PreferencesRepositoryError)
}
