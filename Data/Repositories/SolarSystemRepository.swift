import Foundation
import AstronomyEngine

actor SolarSystemRepository: SolarSystemRepositoryProtocol {
    private let calculator: SolarSystemCalculator
    private var cached: (date: Date, observer: ObserverLocation, height: Double, positions: [SolarSystemPosition])?
    private let riseSetWorker: RiseSetWorker

    init(calculator: SolarSystemCalculator = SolarSystemCalculator()) {
        self.calculator = calculator
        riseSetWorker = RiseSetWorker(calculator: calculator)
    }

    func positions(context: ObservationContext, heightMeters: Double) async throws -> [SolarSystemPosition] {
        if let cached, cached.observer == context.observer, cached.height == heightMeters,
           cached.date == context.date { return cached.positions }
        try Task.checkCancellation()
        let positions = try calculator.positions(context: context, heightMeters: heightMeters)
        try Task.checkCancellation()
        cached = (context.date,context.observer,heightMeters,positions)
        return positions
    }

    func riseSet(body: SolarSystemBody, observer: ObserverLocation, date: Date, heightMeters: Double) async throws -> SolarRiseSet {
        try await riseSetWorker.calculate(body: body, observer: observer, date: date, heightMeters: heightMeters)
    }

    /// Rise/set searches can take longer than a positional sample; serialize them separately.
    private actor RiseSetWorker {
        let calculator: SolarSystemCalculator
        private var cached: (body: SolarSystemBody, observer: ObserverLocation, height: Double, utcDay: Double, result: SolarRiseSet)?

        init(calculator: SolarSystemCalculator) { self.calculator = calculator }

        func calculate(body: SolarSystemBody, observer: ObserverLocation, date: Date, heightMeters: Double) throws -> SolarRiseSet {
            try Task.checkCancellation()
            let utcDay = floor(date.timeIntervalSince1970 / 86400)
            if let cached, cached.body == body, cached.observer == observer,
               cached.height == heightMeters, cached.utcDay == utcDay { return cached.result }
            let result = try calculator.riseSet(body: body, observer: observer, date: date, heightMeters: heightMeters)
            try Task.checkCancellation()
            cached = (body, observer, heightMeters, utcDay, result)
            return result
        }
    }
}
