import Foundation
import AstronomyEngine
import Observation

@MainActor @Observable
final class SolarSystemDetailViewModel {
    private let repository: any SolarSystemRepositoryProtocol
    private(set) var riseSet: SolarRiseSet?
    private(set) var loading = false
    @ObservationIgnored private var requestID: UUID?
    init(repository: any SolarSystemRepositoryProtocol) { self.repository = repository }

    func load(body: SolarSystemBody, observer: ObserverLocation, date: Date, heightMeters: Double) async {
        let id = UUID()
        requestID = id
        loading = true
        riseSet = nil
        do {
            let result = try await repository.riseSet(body:body,observer:observer,date:date,heightMeters:heightMeters)
            try Task.checkCancellation()
            guard requestID == id else { return }
            riseSet = result
            loading = false
        } catch { if requestID == id { loading = false } }
    }
}
