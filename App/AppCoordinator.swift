import Foundation
import Observation

@MainActor
protocol AppRouting: AnyObject {
    func push(_ route: AppRoute)
    func pop()
    func popToRoot()
    func present(_ sheet: AppSheet)
    func presentFullScreen(_ cover: AppFullScreenCover)
    func dismiss()
}

@MainActor
@Observable
final class AppCoordinator: AppRouting {
    // Writable bindings allow NavigationStack, sheet and cover to handle native dismissal.
    var path: [AppRoute] = []
    var sheet: AppSheet?
    var fullScreenCover: AppFullScreenCover?

    func push(_ route: AppRoute) {
        path.append(route)
    }

    func pop() {
        guard !path.isEmpty else { return }
        path.removeLast()
    }

    func popToRoot() {
        path.removeAll()
    }

    func present(_ sheet: AppSheet) {
        fullScreenCover = nil
        self.sheet = sheet
    }

    func presentFullScreen(_ cover: AppFullScreenCover) {
        sheet = nil
        fullScreenCover = cover
    }

    func dismissSheet() {
        sheet = nil
    }

    func dismissFullScreenCover() {
        fullScreenCover = nil
    }

    func dismiss() {
        if fullScreenCover != nil {
            dismissFullScreenCover()
        } else {
            dismissSheet()
        }
    }

    @discardableResult
    func handle(url: URL) -> Bool {
        guard url.scheme?.lowercased() == "skyexplorer",
              let host = url.host?.lowercased(),
              url.path.isEmpty || url.path == "/" else { return false }

        let destination: [AppRoute]
        switch host {
        case "sky-map": destination = []
        case "search": destination = [.search]
        case "settings": destination = [.settings]
        case "observations": destination = [.observations]
        default: return false
        }

        dismissSheet()
        dismissFullScreenCover()
        path = destination
        return true
    }
}
