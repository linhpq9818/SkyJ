import XCTest

final class SkyExplorerUITests: XCTestCase {
    @MainActor
    func testLaunchSearchAndFind() {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()

        XCTAssertTrue(app.buttons["searchButton"].waitForExistence(timeout: 10))
        app.buttons["searchButton"].tap()
        XCTAssertTrue(app.navigationBars["Explore stars"].waitForExistence(timeout: 5))
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("Sirius")
        XCTAssertTrue(app.buttons["star-HIP 32349"].waitForExistence(timeout: 5))
        app.buttons["star-HIP 32349"].tap()
        XCTAssertTrue(app.buttons["settingsButton"].waitForExistence(timeout: 5))

    }

    @MainActor
    func testSettingsAndModalNavigation() {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()

        let settings = app.buttons["settingsButton"]
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
        settings.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))

        app.buttons["editLocationButton"].tap()
        XCTAssertTrue(app.textFields["latitudeField"].waitForExistence(timeout: 5))
        app.buttons["cancelLocationButton"].tap()
        XCTAssertTrue(app.buttons["aboutButton"].waitForExistence(timeout: 5))

        app.buttons["aboutButton"].tap()
        XCTAssertTrue(app.navigationBars["About"].waitForExistence(timeout: 5))
        app.buttons["aboutDoneButton"].tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
    }
}
