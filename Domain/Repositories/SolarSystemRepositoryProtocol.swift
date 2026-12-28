import Foundation
import AstronomyEngine

protocol SolarSystemRepositoryProtocol: Sendable {
    func positions(context: ObservationContext, heightMeters: Double) async throws -> [SolarSystemPosition]
    func riseSet(body: SolarSystemBody, observer: ObserverLocation, date: Date, heightMeters: Double) async throws -> SolarRiseSet
}
