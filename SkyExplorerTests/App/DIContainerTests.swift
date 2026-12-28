import XCTest
import AstronomyEngine
@testable import SkyExplorer

@MainActor
final class DIContainerTests: XCTestCase {
    func testCompositionRootInjectsMockRepositoryAndRoutes() async throws {
        let location = try XCTUnwrap(ObserverLocation(latitude: -33.87, longitude: 151.21))
        let preferences = AppPreferences(
            observer: ObserverPreference(location: location, source: .manual),
            showsDecorativeStars: false
        )
        let repository = MemoryPreferencesRepository(preferences: preferences)
        let fixedDate = Date(timeIntervalSince1970: 1_000_000)

        let container = DIContainer.test(preferencesRepository: repository, now: { fixedDate })
        XCTAssertEqual(container.configuration.environment, .test)
        XCTAssertEqual(container.skyMapViewModel.state.preferences, preferences)
        XCTAssertEqual(container.skyMapViewModel.state.currentDate, fixedDate)

        container.skyMapCoordinator.showSettings()
        XCTAssertEqual(container.coordinator.path, [.settings])

        container.skyMapViewModel.setDecorativeStars(true)
        XCTAssertEqual(repository.savedPreferences?.showsDecorativeStars, true)
    }

    func testPreviewAndTestDependencyGraphsAreIndependent() async {
        let first = DIContainer.preview()
        let second = DIContainer.preview()
        let test = DIContainer.test()

        first.skyMapCoordinator.showSearch()
        first.skyMapViewModel.setDecorativeStars(false)

        XCTAssertEqual(first.configuration.environment, .preview)
        XCTAssertTrue(second.coordinator.path.isEmpty)
        XCTAssertTrue(second.skyMapViewModel.state.showsDecorativeStars)
        XCTAssertEqual(test.configuration.environment, .test)
        XCTAssertTrue(test.skyMapViewModel.state.showsDecorativeStars)
    }

    func testLiveRepositoryPreservesLegacyObserverAndSavesPreferences() async throws {
        let suiteName = "SkyExplorerTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(try JSONEncoder().encode(ObserverPreference.initial), forKey: "observer.preference.v1")

        let container = DIContainer.live(defaults: defaults)
        XCTAssertEqual(container.configuration.environment, .live)
        XCTAssertEqual(container.skyMapViewModel.state.observer, .initial)

        container.skyMapViewModel.setDecorativeStars(false)
        let reopened = DIContainer.live(defaults: defaults)
        XCTAssertFalse(reopened.skyMapViewModel.state.showsDecorativeStars)
    }

    func testAstronomyEngineIsRegisteredAndCanBeInjected() async throws {
        let container = DIContainer.preview()
        let instant = Date(timeIntervalSince1970: 946_728_000)
        let context = try container.astronomyEngine.makeObservationContext(observer: .greenwich, date: instant)
        XCTAssertEqual(context.julianDate, 2_451_545)

        struct RefusingEngine: AstronomyEngineProtocol {
            let base = AstronomyEngine()

            func makeObservationContext(observer: ObserverLocation, date: Date) throws(AstronomyError) -> ObservationContext {
                throw .dateOutOfSupportedRange
            }

            func observe(coordinate: EquatorialCoordinate, context: ObservationContext) throws(AstronomyError) -> ObservationResult {
                try base.observe(coordinate: coordinate, context: context)
            }

            func observe(coordinates: [EquatorialCoordinate], context: ObservationContext) throws(AstronomyError) -> [ObservationResult] {
                try base.observe(coordinates: coordinates, context: context)
            }

            func equatorialCoordinate(from horizontal: HorizontalCoordinate, context: ObservationContext, frame: EquatorialFrame) throws(AstronomyError) -> EquatorialCoordinate {
                try base.equatorialCoordinate(from: horizontal, context: context, frame: frame)
            }
        }

        let testContainer = DIContainer.test(astronomyEngine: RefusingEngine())
        XCTAssertThrowsError(try testContainer.astronomyEngine.makeObservationContext(observer: .greenwich, date: instant)) { error in
            XCTAssertEqual(error as? AstronomyError, .dateOutOfSupportedRange)
        }
        XCTAssertEqual(testContainer.skyMapViewModel.state.observer, .initial)
    }
}
