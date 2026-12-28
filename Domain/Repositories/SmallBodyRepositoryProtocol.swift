import Foundation
import AstronomyEngine

protocol SmallBodyRepositoryProtocol: Sendable {
    func catalog() async -> [SmallBodyOrbit]
    func trajectory(orbit: SmallBodyOrbit, observer: ObserverPreference, from start: Date) async throws -> [SmallBodyPosition]
    func download(designation: String, date: Date, progress: (@Sendable (Double?) -> Void)?) async throws -> SmallBodyOrbit
}
extension SmallBodyRepositoryProtocol {
    func download(designation: String, date: Date) async throws -> SmallBodyOrbit {
        try await download(designation: designation,date:date,progress:nil)
    }
}
