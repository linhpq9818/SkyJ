import SwiftUI
import BackgroundTasks

struct RootView: View {
    let model: SkyMapViewModel
    @Bindable var coordinator: AppCoordinator
    let skyMapCoordinator: SkyMapCoordinator
    let configuration: AppConfiguration
    let searchViewModel: StarSearchViewModel

    @Environment(\.scenePhase) private var scenePhase

    /// Keep Metal rendering alive beneath partially presented sheets; pause when pushed or covered full-screen.
    private var skyMapVisible: Bool { coordinator.path.isEmpty && coordinator.fullScreenCover == nil }
    private var skyTrackingVisible: Bool { skyMapVisible && coordinator.sheet == nil }

    var body: some View {
        NavigationStack(path: $coordinator.path) {
            SkyMapView(model: model, coordinator: skyMapCoordinator, isVisible: skyMapVisible, cameraVisible: skyTrackingVisible)
                .navigationDestination(for: AppRoute.self) { route in
                    switch route {
                    case .search:
                        SearchView(model: model, onFind: { star in model.find(star); coordinator.popToRoot() }, onConstellation: { definition in
                            model.selectConstellation(definition); coordinator.popToRoot(); skyMapCoordinator.showConstellationDetails()
                        }, onSolarBody: { body in
                            model.selectSolarBody(body); coordinator.popToRoot(); skyMapCoordinator.showSolarSystemDetails()
                        }, onDeepSky: { object in
                            model.selectDeepSky(object); coordinator.popToRoot(); coordinator.present(.deepSkyDetails)
                        }, search: searchViewModel, onSatellite: { orbit in
                            coordinator.popToRoot(); model.findSatellite(orbit); coordinator.present(.satelliteDetails)
                        }, onSmallBody: { orbit in
                            coordinator.popToRoot(); model.findSmallBody(orbit); coordinator.present(.smallBodyDetails)
                        }, onMeteor: { target, date in
                            coordinator.popToRoot(); model.jump(to: date, target: target)
                        }, onEvent: { target, date in
                            coordinator.popToRoot(); model.jump(to: date, target: target)
                        })
                    case .observations:
                        ObservationHubView(model: model, onFind: { target, date in
                            coordinator.dismiss(); coordinator.popToRoot()
                            model.jump(to: date, target: target)
                        })
                    case .settings:
                        SettingsView(
                            model: model,
                            onEditLocation: skyMapCoordinator.editLocation,
                            onAbout: { coordinator.presentFullScreen(.about) }
                        )
                    }
                }
        }
        .tint(AppColors.accentBlue)
        .sheet(item: $coordinator.sheet) { sheet in
            switch sheet {
            case .starDetails:
                if let star = model.selectedStar {
                    StarDetailView(star: star, model: model, onCenter: {
                        coordinator.dismissSheet()
                        model.find(star)
                    }, onClose: coordinator.dismissSheet)
                    .presentationDetents([.medium, .large])
                }
            case .meteorDetails:
                if let target = model.selectedMeteor, let shower = MeteorShower.all.first(where: { "meteor:"+$0.id == target.id }) {
                    NavigationStack {
                        MeteorShowerDetailView(model:model,shower:shower,onFind:{ target,date in
                            coordinator.dismissSheet(); model.jump(to:date,target:target)
                        }).toolbar { Button("Close", action:coordinator.dismissSheet) }
                    }.presentationDetents([.medium,.large])
                }
            case .smallBodyDetails:
                if let orbit = model.selectedSmallBody {
                    NavigationStack {
                        SmallBodyDetailView(model: model, orbit: orbit, onFind: { orbit in
                            coordinator.dismissSheet(); model.findSmallBody(orbit)
                        }).toolbar { Button("Close", action: coordinator.dismissSheet) }
                    }.presentationDetents([.medium, .large])
                }
            case .satelliteDetails:
                if let orbit = model.selectedSatellite {
                    NavigationStack {
                        SatelliteDetailView(model: model, orbit: orbit, onFind: { orbit in
                            coordinator.dismissSheet(); model.findSatellite(orbit)
                        }).toolbar { Button("Close", action: coordinator.dismissSheet) }
                    }.presentationDetents([.medium, .large])
                }
            case .deepSkyDetails:
                if let object = model.selectedDeepSky {
                    DeepSkyDetailView(object: object, model: model, onFind: {
                        coordinator.dismissSheet(); model.findDeepSky(object)
                    }, onClose: coordinator.dismissSheet)
                    .presentationDetents([.medium, .large])
                }
            case .constellationDetails:
                if let constellation = model.selectedConstellation {
                    ConstellationDetailView(item: constellation, model: model, onFind: {
                        coordinator.dismissSheet(); model.findConstellation(constellation)
                    }, onClose: coordinator.dismissSheet)
                    .presentationDetents([.medium, .large])
                }
            case .solarSystemDetails:
                if let body = model.selectedSolarBody, let details = model.solarDetails {
                    SolarSystemDetailView(celestialBody:body,model:model,details:details,onFind:{
                        coordinator.dismissSheet(); model.findSolarBody(body)
                    },onClose:coordinator.dismissSheet).presentationDetents([.medium,.large])
                }
            case .manualLocation:
                ManualLocationView(model: model, onClose: coordinator.dismissSheet)
            }
        }
        .fullScreenCover(item: $coordinator.fullScreenCover) { cover in
            switch cover {
            case .about:
                AboutView(version: configuration.version, onClose: coordinator.dismissFullScreenCover)
            }
        }
        .alert("Star below horizon", isPresented: Binding(
            get: { model.pendingBelowHorizonStar != nil },
            set: { if !$0 { model.cancelBelowHorizonFind() } }
        ), presenting: model.pendingBelowHorizonStar) { star in
            Button("Reveal sky") { model.find(star, revealBelow: true); model.cancelBelowHorizonFind() }
            Button("Cancel", role: .cancel) { model.cancelBelowHorizonFind() }
        } message: { _ in
            Text("This star is below your geometric horizon. Reveal the below-horizon sky to center it.")
        }
        .task {
            await model.loadCatalog()
            if let payload = UserDefaults.standard.dictionary(forKey: "skyexplorer.pendingReminder") { openReminder(payload) }
        }
        .onOpenURL { coordinator.handle(url: $0) }
        .onReceive(NotificationCenter.default.publisher(for: .skyReminderOpened)) { notification in
            if let payload = notification.userInfo { openReminder(payload) }
        }
        .task(id: model.observer.location) {
            await model.reminders.rescheduleLocalEvents { interval, target in try await model.calendarEvents(interval: interval, includeDaily: true, additionalSatelliteID: target?.kind == .satellite ? target?.bodyID : nil) }
        }
        .onChange(of: skyTrackingVisible, initial: true) { _, visible in model.tracking.setVisible(visible) }
        .onChange(of: scenePhase, initial: true) { _, phase in
            model.setForeground(phase == .active)
            if phase == .background {
                Task {
                    guard await model.satellites.catalog() != nil else { return }
                    let request = BGAppRefreshTaskRequest(identifier: "app.skyexplorer.satellites")
                    request.earliestBeginDate = Date().addingTimeInterval(7200)
                    try? BGTaskScheduler.shared.submit(request)
                }
            }
        }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            await model.runClock()
        }
    }
    private func openReminder(_ payload: [AnyHashable: Any]) {
        guard let timestamp = payload["time"] as? Double else { return }
        UserDefaults.standard.removeObject(forKey: "skyexplorer.pendingReminder")
        let id = payload["id"] as? String
        let decoded = (payload["target"] as? Data).flatMap { try? JSONDecoder().decode(ObservationTarget.self, from: $0) }
        let target = decoded ?? model.library.events.first(where: { $0.id == id })?.target ?? model.library.sessions.first(where: { $0.id.uuidString == id })?.target
        coordinator.dismiss(); coordinator.popToRoot(); model.jump(to: Date(timeIntervalSince1970: timestamp), target: target)
    }

}

#Preview {
    let container = DIContainer.preview()
    RootView(
        model: container.skyMapViewModel,
        coordinator: container.coordinator,
        skyMapCoordinator: container.skyMapCoordinator,
        configuration: container.configuration,
        searchViewModel: container.searchViewModel
    )
    .preferredColorScheme(.dark)
}
