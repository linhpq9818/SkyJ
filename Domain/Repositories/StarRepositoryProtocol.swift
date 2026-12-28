import Foundation

protocol StarRepositoryProtocol: Sendable {
    func stars() async throws -> [Star]
    func search(_ query: String) async throws -> [Star]
    func star(id: String) async throws -> Star?
    func renderRecords() async throws -> [StarRenderRecord]
}

extension StarRepositoryProtocol {
    func renderRecords() async throws -> [StarRenderRecord] { try await stars().compactMap(StarRenderRecord.init(star:)) }
    func star(id: String) async throws -> Star? { try await stars().first { $0.id == id } }
    func stars(limitingMagnitude: Double) async throws -> [Star] { try await stars().filter { $0.magnitude <= limitingMagnitude } }
}
