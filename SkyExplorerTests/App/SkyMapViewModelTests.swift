import XCTest
import AstronomyEngine
@testable import SkyExplorer

@MainActor
final class SkyMapViewModelTests: XCTestCase {
    func testInitialStateUsesConfigurationAndInjectedClock() async {
        let date = Date(timeIntervalSince1970: 946_728_000)
        let repository = MemoryPreferencesRepository()
        let model = DIContainer.test(preferencesRepository: repository, now: { date }).skyMapViewModel

        XCTAssertEqual(model.state.observer, .initial)
        XCTAssertEqual(model.state.currentDate, date)
        XCTAssertTrue(model.state.showsDecorativeStars)
        XCTAssertNil(model.state.preferencesError)
    }

    func testInjectedClockRefresh() async {
        var date = Date(timeIntervalSince1970: 100)
        let model = DIContainer.test(now: { date }).skyMapViewModel
        XCTAssertEqual(model.state.currentDate, date)

        date = date.addingTimeInterval(60)
        model.refreshTime()
        XCTAssertEqual(model.state.currentDate, date)
    }

    func testManualCoordinatesAreValidatedAndPersisted() async throws {
        let repository = MemoryPreferencesRepository()
        let container = DIContainer.test(preferencesRepository: repository)
        let model = container.skyMapViewModel

        XCTAssertThrowsError(try model.setManualLocation(latitude: 91, longitude: 0)) { error in
            XCTAssertEqual(error as? ManualLocationError, .invalidCoordinates)
        }

        XCTAssertThrowsError(try model.setManualLocation(
            latitudeText: "invalid", longitudeText: "106.7", locale: Locale(identifier: "en_US")
        )) { error in
            XCTAssertEqual(error as? ManualLocationError, .invalidCoordinates)
        }

        try model.setManualLocation(latitude: 10.8, longitude: 106.7)
        XCTAssertEqual(model.state.observer.source, .manual)
        XCTAssertEqual(model.state.observer.location.latitude, 10.8)
        XCTAssertEqual(model.state.observer.location.longitude, 106.7)
        XCTAssertEqual(repository.savedPreferences?.observer, model.state.observer)

        let reopened = DIContainer.test(preferencesRepository: repository)
        XCTAssertEqual(reopened.skyMapViewModel.state.observer, model.state.observer)
    }

    func testVietnameseDecimalCoordinates() async throws {
        let model = DIContainer.test().skyMapViewModel
        try model.setManualLocation(latitudeText: "10,8", longitudeText: "106,7", locale: Locale(identifier: "vi_VN"))
        XCTAssertEqual(model.state.observer.location.latitude, 10.8, accuracy: 0.0001)
        XCTAssertEqual(model.state.observer.location.longitude, 106.7, accuracy: 0.0001)
    }

    func testDecorativePreferenceUpdatesAndFailedSaveKeepsState() async {
        let repository = MemoryPreferencesRepository()
        let model = DIContainer.test(preferencesRepository: repository).skyMapViewModel

        model.setDecorativeStars(false)
        XCTAssertFalse(model.state.showsDecorativeStars)
        XCTAssertEqual(repository.savedPreferences?.showsDecorativeStars, false)

        repository.saveError = .unableToSave
        model.setDecorativeStars(true)
        XCTAssertFalse(model.state.showsDecorativeStars)
        XCTAssertEqual(model.state.preferencesError, .unableToSave)

        model.dismissPreferencesError()
        XCTAssertNil(model.state.preferencesError)
    }

    func testRepositoryErrorUsesDefaultPreferences() async {
        let repository = MemoryPreferencesRepository()
        repository.loadError = .invalidData
        let model = DIContainer.test(preferencesRepository: repository).skyMapViewModel

        XCTAssertEqual(model.state.preferences, .initial)
        XCTAssertEqual(model.state.preferencesError, .invalidData)
    }
}
