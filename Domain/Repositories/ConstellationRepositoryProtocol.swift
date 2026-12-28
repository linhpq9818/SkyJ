import Foundation

protocol ConstellationRepositoryProtocol: Sendable {
    func constellations() async throws -> [Constellation]
}
