import SwiftUI
import BackgroundTasks

@main
@MainActor
struct SkyExplorerApp: App {
    @UIApplicationDelegateAdaptor(ReminderDelegate.self) private var reminderDelegate
    private let container = DIContainer.live()

    var body: some Scene {
        let repository = container.skyMapViewModel.satellites
        WindowGroup {
            RootView(
                model: container.skyMapViewModel,
                coordinator: container.coordinator,
                skyMapCoordinator: container.skyMapCoordinator,
                configuration: container.configuration,
                searchViewModel: container.searchViewModel
            )
            .preferredColorScheme(.dark)
        }
        .backgroundTask(.appRefresh("app.skyexplorer.satellites")) {
            if await repository.catalog() != nil {
                _ = try? await repository.refresh()
                await MainActor.run {
                    let request = BGAppRefreshTaskRequest(identifier: "app.skyexplorer.satellites")
                    request.earliestBeginDate = Date().addingTimeInterval(7200)
                    try? BGTaskScheduler.shared.submit(request)
                }
            }
        }
    }
}
