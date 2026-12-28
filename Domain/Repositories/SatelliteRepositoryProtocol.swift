import Foundation
import AstronomyEngine

struct SatelliteCatalog: Codable, Sendable {
    let downloaded: Date
    let orbits: [SatelliteOrbit]
    var groupUpdated: [String: Date]? = nil
}
protocol SatelliteRepositoryProtocol: Sendable {
    func catalog() async -> SatelliteCatalog?
    func refresh(group: String, progress: (@Sendable (Double?) -> Void)?) async throws -> SatelliteCatalog
    func importCatalog(_ data: Data, group: String) async throws -> SatelliteCatalog
    func passes(orbit: SatelliteOrbit, observer: ObserverPreference, interval: DateInterval) async throws -> [SatellitePass]
    func trajectory(orbit: SatelliteOrbit, observer: ObserverPreference, from start: Date) async throws -> [SatellitePosition]
}
extension SatelliteRepositoryProtocol {
    func refresh(group: String = "stations") async throws -> SatelliteCatalog { try await refresh(group: group, progress: nil) }
    func importCatalog(_ data: Data) async throws -> SatelliteCatalog { try await importCatalog(data, group: "import") }
}
