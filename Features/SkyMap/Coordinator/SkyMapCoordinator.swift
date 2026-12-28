import Foundation

@MainActor
final class SkyMapCoordinator {
    private let router: any AppRouting

    init(router: any AppRouting) {
        self.router = router
    }

    func showSearch() {
        router.push(.search)
    }

    func showObservations() { router.push(.observations) }

    func showSettings() {
        router.push(.settings)
    }

    func editLocation() {
        router.present(.manualLocation)
    }
    func showSolarSystemDetails() { router.present(.solarSystemDetails) }
    func showConstellationDetails() { router.present(.constellationDetails) }
    func showMeteorDetails() { router.present(.meteorDetails) }
    func showSmallBodyDetails() { router.present(.smallBodyDetails) }
    func showSatelliteDetails() { router.present(.satelliteDetails) }
    func showDeepSkyDetails() { router.present(.deepSkyDetails) }
    func showStarDetails() { router.present(.starDetails) }
}
