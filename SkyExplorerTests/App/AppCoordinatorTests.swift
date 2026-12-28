import XCTest
@testable import SkyExplorer

@MainActor
final class AppCoordinatorTests: XCTestCase {
    func testPushPopAndPopToRoot() async {
        let coordinator = AppCoordinator()
        XCTAssertTrue(coordinator.path.isEmpty)

        coordinator.push(.search)
        coordinator.push(.settings)
        XCTAssertEqual(coordinator.path, [.search, .settings])

        coordinator.pop()
        XCTAssertEqual(coordinator.path, [.search])

        coordinator.popToRoot()
        XCTAssertTrue(coordinator.path.isEmpty)
        coordinator.pop()
        XCTAssertTrue(coordinator.path.isEmpty)
    }

    func testSheetAndFullScreenPresentationAndDismissal() async {
        let coordinator = AppCoordinator()
        coordinator.present(.manualLocation)
        XCTAssertEqual(coordinator.sheet, .manualLocation)
        XCTAssertNil(coordinator.fullScreenCover)

        coordinator.dismiss()
        XCTAssertNil(coordinator.sheet)

        coordinator.presentFullScreen(.about)
        XCTAssertEqual(coordinator.fullScreenCover, .about)
        coordinator.dismissFullScreenCover()
        XCTAssertNil(coordinator.fullScreenCover)

        coordinator.present(.manualLocation)
        coordinator.presentFullScreen(.about)
        XCTAssertNil(coordinator.sheet)
        XCTAssertEqual(coordinator.fullScreenCover, .about)

        coordinator.dismiss()
        XCTAssertNil(coordinator.fullScreenCover)
        coordinator.present(.manualLocation)
        coordinator.dismissSheet()
        XCTAssertNil(coordinator.sheet)
    }

    func testDeepLinksResetNavigationAndDismissPresentation() async throws {
        let coordinator = AppCoordinator()
        coordinator.push(.settings)
        coordinator.present(.manualLocation)

        XCTAssertTrue(coordinator.handle(url: try XCTUnwrap(URL(string: "skyexplorer://search"))))
        XCTAssertEqual(coordinator.path, [.search])
        XCTAssertNil(coordinator.sheet)

        XCTAssertFalse(coordinator.handle(url: try XCTUnwrap(URL(string: "https://example.com/settings"))))
        XCTAssertEqual(coordinator.path, [.search])

        XCTAssertTrue(coordinator.handle(url: try XCTUnwrap(URL(string: "skyexplorer://sky-map"))))
        XCTAssertTrue(coordinator.path.isEmpty)
    }

    func testSkyMapCoordinatorRoutesToAppCoordinator() async {
        let appCoordinator = AppCoordinator()
        let skyMapCoordinator = SkyMapCoordinator(router: appCoordinator)

        skyMapCoordinator.showSearch()
        XCTAssertEqual(appCoordinator.path, [.search])
        appCoordinator.popToRoot()

        skyMapCoordinator.showSettings()
        XCTAssertEqual(appCoordinator.path, [.settings])

        skyMapCoordinator.editLocation()
        XCTAssertEqual(appCoordinator.sheet, .manualLocation)
    }
}
