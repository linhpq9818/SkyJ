import Foundation

@MainActor
protocol ObservationLibraryRepositoryProtocol {
    func load() -> Data?
    func save(_ data: Data)
}
