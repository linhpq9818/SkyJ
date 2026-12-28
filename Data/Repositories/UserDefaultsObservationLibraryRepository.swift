import Foundation

@MainActor
struct UserDefaultsObservationLibraryRepository: ObservationLibraryRepositoryProtocol {
    let defaults: UserDefaults
    private let key = "skyexplorer.observationLibrary.v1"
    func load() -> Data? { defaults.data(forKey: key) }
    func save(_ data: Data) { defaults.set(data, forKey: key) }
}
