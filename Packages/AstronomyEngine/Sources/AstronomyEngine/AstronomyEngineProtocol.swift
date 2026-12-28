import Foundation

public protocol AstronomyEngineProtocol: Sendable {
    func makeObservationContext(observer: ObserverLocation, date: Date) throws(AstronomyError) -> ObservationContext
    func observe(coordinate: EquatorialCoordinate, context: ObservationContext) throws(AstronomyError) -> ObservationResult
    func observe(coordinates: [EquatorialCoordinate], context: ObservationContext) throws(AstronomyError) -> [ObservationResult]
    func equatorialCoordinate(
        from horizontal: HorizontalCoordinate, context: ObservationContext, frame: EquatorialFrame
    ) throws(AstronomyError) -> EquatorialCoordinate
}
