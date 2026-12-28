import Foundation
import AstronomyEngine

/// Owns one dependency graph per app or preview. Features receive their individual dependencies.
@MainActor
final class DIContainer {
    let configuration: AppConfiguration
    let coordinator: AppCoordinator
    let skyMapCoordinator: SkyMapCoordinator
    let skyMapViewModel: SkyMapViewModel
    let searchViewModel: StarSearchViewModel
    let astronomyEngine: any AstronomyEngineProtocol

    init(
        configuration: AppConfiguration,
        preferencesRepository: any AppPreferencesRepositoryProtocol,
        astronomyEngine: any AstronomyEngineProtocol = AstronomyEngine(),
        starRepository: any StarRepositoryProtocol = MockStarRepository(values: []),
        constellationRepository: (any ConstellationRepositoryProtocol)? = nil,
        solarSystemRepository: (any SolarSystemRepositoryProtocol)? = nil,
        deepSkyRepository: (any DeepSkyRepositoryProtocol)? = nil,
        library: ObservationLibrary? = nil,
        satellites: (any SatelliteRepositoryProtocol)? = nil,
        smallBodies: (any SmallBodyRepositoryProtocol)? = nil,
        locationService: (any LocationServiceProtocol)? = nil,
        motionService: (any MotionServiceProtocol)? = nil,
        now: @escaping @MainActor () -> Date
    ) {
        self.configuration = configuration
        self.astronomyEngine = astronomyEngine
        searchViewModel = StarSearchViewModel(repository: starRepository, constellationRepository: constellationRepository, deepSkyRepository: deepSkyRepository)
        let coordinator = AppCoordinator()
        self.coordinator = coordinator
        skyMapCoordinator = SkyMapCoordinator(router: coordinator)
        skyMapViewModel = SkyMapViewModel(
            repository: preferencesRepository,
            configuration: configuration,
            astronomyEngine: astronomyEngine,
            starRepository: starRepository,
            constellationRepository: constellationRepository,
            solarSystemRepository: solarSystemRepository,
            deepSkyRepository: deepSkyRepository,
            library: library,
            satellites: satellites,
            smallBodies: smallBodies,
            locationService: locationService,
            motionService: motionService,
            now: now
        )
    }

    static func live(defaults: UserDefaults = .standard, bundle: Bundle = .main) -> DIContainer {
        DIContainer(
            configuration: .live(bundle: bundle),
            preferencesRepository: UserDefaultsPreferencesRepository(defaults: defaults),
            starRepository: LocalStarRepository(url: bundle.url(forResource: "stars", withExtension: "sqlite")),
            constellationRepository: LocalConstellationRepository(url: bundle.url(forResource: "constellations", withExtension: "json")),
            solarSystemRepository: SolarSystemRepository(),
            deepSkyRepository: DeepSkyRepository(url: bundle.url(forResource: "deepsky", withExtension: "sqlite")),
            library: ObservationLibrary(repository: UserDefaultsObservationLibraryRepository(defaults: defaults)),
            satellites: SatelliteRepository(file: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.appendingPathComponent("SkyExplorer/satellites.json"), seed:bundle.url(forResource:"satellites",withExtension:"json")),
            smallBodies: SmallBodyRepository(file: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.appendingPathComponent("SkyExplorer/smallbodies.json"), seed: bundle.url(forResource: "smallbodies", withExtension: "json")),
            locationService: LocationService(),
            motionService: MotionService(),
            now: { Date() }
        )
    }

    static func preview() -> DIContainer {
        DIContainer(
            configuration: .preview,
            preferencesRepository: MemoryPreferencesRepository(),
            starRepository: LocalStarRepository(url: Bundle.main.url(forResource: "stars", withExtension: "sqlite")),
            constellationRepository: LocalConstellationRepository(url: Bundle.main.url(forResource: "constellations", withExtension: "json")),
            solarSystemRepository: SolarSystemRepository(),
            deepSkyRepository: DeepSkyRepository(url: Bundle.main.url(forResource: "deepsky", withExtension: "sqlite")),
            smallBodies: SmallBodyRepository(file: nil, seed: Bundle.main.url(forResource: "smallbodies", withExtension: "json")),
            now: { Date(timeIntervalSince1970: 1_767_225_600) }
        )
    }

    static func test(
        preferencesRepository: any AppPreferencesRepositoryProtocol = MemoryPreferencesRepository(),
        astronomyEngine: any AstronomyEngineProtocol = AstronomyEngine(),
        now: @escaping @MainActor () -> Date = { Date(timeIntervalSince1970: 946_728_000) }
    ) -> DIContainer {
        DIContainer(configuration: .test, preferencesRepository: preferencesRepository, astronomyEngine: astronomyEngine, now: now)
    }
}
