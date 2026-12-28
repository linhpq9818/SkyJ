import Foundation
import Observation
import AstronomyEngine

@MainActor @Observable
final class StarSearchViewModel {
    private let repository: any StarRepositoryProtocol
    private let constellationRepository: (any ConstellationRepositoryProtocol)?
    private let deepSkyRepository: (any DeepSkyRepositoryProtocol)?
    private(set) var deepSkyResults: [DeepSkyObject] = []
    init(repository: any StarRepositoryProtocol, constellationRepository: (any ConstellationRepositoryProtocol)? = nil, deepSkyRepository: (any DeepSkyRepositoryProtocol)? = nil) {
        self.deepSkyRepository = deepSkyRepository
        self.repository = repository; self.constellationRepository = constellationRepository
    }
    private(set) var constellationResults: [Constellation] = []
    var solarResults: [SolarSystemBody] {
        let term = query.trimmingCharacters(in:.whitespacesAndNewlines)
        return term.isEmpty ? SolarSystemBody.allCases : SolarSystemBody.allCases.filter { $0.matches(term) }
    }
    var query = ""
    private(set) var results: [Star] = []
    private(set) var loading = false
    private(set) var failed = false
    func search() async {
        loading = true
        failed = false
        do {
            try await Task.sleep(for: .milliseconds(120))
            let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
            let matches = try await repository.search(term)
            let constellations = (try? await constellationRepository?.constellations()) ?? []
            let deepSky = (try? await deepSkyRepository?.search(term)) ?? []
            try Task.checkCancellation()
            deepSkyResults = deepSky
            results = matches
            constellationResults = term.isEmpty ? constellations : constellations.filter { $0.matches(term) }
            loading = false
        } catch is CancellationError {} catch { failed = true; loading = false }
    }
}
