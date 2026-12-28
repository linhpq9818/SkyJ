import Foundation
import Observation
import AstronomyEngine
import simd

@MainActor
@Observable
final class SkyMapViewModel {
    private let repository: any AppPreferencesRepositoryProtocol
    private let configuration: AppConfiguration
    private let now: @MainActor () -> Date

    private(set) var preferences: AppPreferences
    private(set) var preferencesError: PreferencesRepositoryError?
    let time: ObservationTimeController
    let library: ObservationLibrary
    let planner = ObservationPlanner()
    private let membership: ConstellationMembership
    func constellation(for coordinate: EquatorialCoordinate) -> String? { membership.constellation(for: coordinate) }
    let satellites: any SatelliteRepositoryProtocol
    let smallBodies: any SmallBodyRepositoryProtocol
    private(set) var selectedSmallBody: SmallBodyOrbit?
    private(set) var selectedMeteor: ObservationTarget?
    @ObservationIgnored private var smallBodyPendingFocus = false
    @ObservationIgnored private var trajectoryTask: Task<Void,Never>?
    @ObservationIgnored private var trajectoryAnchor: Date?
    @ObservationIgnored private var trajectoryObserver: ObserverLocation?
    private(set) var selectedSatellite: SatelliteOrbit?
    @ObservationIgnored private var satellitePendingFocus = false
    let reminders = ObservationReminders()
    let subscription = SubscriptionModel()
    @ObservationIgnored private var pendingTarget: ObservationTarget?
    var state: SkyMapState { SkyMapState(preferences: preferences, currentDate: time.date, preferencesError: preferencesError) }
    var observer: ObserverPreference { preferences.observer }
    var timeZone: TimeZone { observer.timeZoneIdentifier.flatMap({ TimeZone(identifier: $0) }) ?? .gmt }
    @ObservationIgnored private var lastPlaybackSample = ContinuousClock().now
    @ObservationIgnored private var solarPending = false
    private let astronomyEngine: any AstronomyEngineProtocol
    private let starRepository: any StarRepositoryProtocol
    private let constellationRepository: (any ConstellationRepositoryProtocol)?
    private let deepSkyRepository: (any DeepSkyRepositoryProtocol)?
    private let solarSystemRepository: (any SolarSystemRepositoryProtocol)?
    let solarDetails: SolarSystemDetailViewModel?
    @ObservationIgnored private var solarTask: Task<Void, Never>?
    @ObservationIgnored private var solarKey: SolarUpdateKey?
    private(set) var solarUnavailable = false
    @ObservationIgnored let cameraSession: SkyCameraSession
    let tracking: SkyTrackingController
    private let locationService: (any LocationServiceProtocol)?
    private(set) var locationStatus: LocationStatus = .manual
    @ObservationIgnored private var isForeground = false
    @ObservationIgnored private var lastLocationRequest: Date?
    var automaticLocation: Bool { self.preferences.automaticLocation ?? false }
    var headingOffset: Double { self.preferences.headingOffset ?? 0 }
    private(set) var renderInput = SkyRenderInput()
    private(set) var observationContext: ObservationContext?
    private(set) var selectedStar: Star?
    private var selectedDefinition: Constellation?
    @ObservationIgnored private var selectionTask: Task<Bool, Never>?
    private(set) var catalogError = false
    private(set) var deepSkyError = false
    private(set) var loading = false
    private(set) var pendingBelowHorizonStar: Star?
    var display: SkyDisplayPreferences { self.preferences.display ?? SkyDisplayPreferences() }
    var selectedObservation: ObservationResult? {
        guard let coordinate = selectedStar?.coordinates, let context = observationContext else { return nil }
        return try? astronomyEngine.observe(coordinate: coordinate, context: context)
    }
    func loadCatalog() async {
        guard !loading, renderInput.catalog == nil || (deepSkyRepository != nil && renderInput.deepSkyCatalog == nil) else { return }
        loading = true
        defer { loading = false }
        do {
            if renderInput.catalog == nil {
                let records = try await starRepository.renderRecords()
                let definitions = (try? await constellationRepository?.constellations()) ?? []
                let catalog = await Task.detached { SkyRenderCatalog(records: records, definitions: definitions) }.value
                try Task.checkCancellation()
                guard !catalog.stars.isEmpty else { catalogError = true; return }
                renderInput.catalog = catalog
                catalogError = false
                updateSky()
                if !tracking.enabled { recenter() }
            }
            if let deepSkyRepository, renderInput.deepSkyCatalog == nil {
                do {
                    let objects = try await deepSkyRepository.markers()
                    let deepSky = await Task.detached { DeepSkyRenderCatalog(objects: objects) }.value
                    try Task.checkCancellation()
                    renderInput.deepSkyCatalog = deepSky
                    deepSkyError = deepSky.objects.isEmpty
                } catch is CancellationError {} catch { deepSkyError = true }
            }
        } catch is CancellationError {} catch { catalogError = true }
    }
    func observation(for star: Star) -> ObservationResult? {
        guard let coordinate = star.coordinates, let context = observationContext else { return nil }
        return try? astronomyEngine.observe(coordinate: coordinate, context: context)
    }
    var selectedDeepSky: DeepSkyObject? { renderInput.selectedDeepSky }
    func deepSkyMetadata() async throws -> [String:String] {
        guard let deepSkyRepository else { throw StarCatalogError.missing }
        return try await deepSkyRepository.metadata()
    }
    func deepSkySearch(_ query: String) async throws -> [DeepSkyObject] {
        guard let deepSkyRepository else { throw StarCatalogError.missing }
        return try await deepSkyRepository.search(query)
    }
    func observation(for object: DeepSkyObject) -> ObservationResult? {
        guard let coordinate = object.coordinate, let context = observationContext else { return nil }
        return try? astronomyEngine.observe(coordinate: coordinate, context: context)
    }
    func selectDeepSky(_ object: DeepSkyObject) {
        selectionTask?.cancel()
        updateSelection(nil, star: nil)
        renderInput.selectedDeepSky = object
    }
    func findDeepSky(_ object: DeepSkyObject) {
        guard let position = observation(for: object) else { return }
        selectDeepSky(object)
        if !position.isAboveHorizon {
            var settings = display; settings.below = true; setDisplay(settings)
        }
        if tracking.enabled { renderInput.guidanceDeepSky = true; return }
        renderInput.focus = CameraFocus(direction: SIMD3(Float(position.direction.x), Float(position.direction.z), -Float(position.direction.y)), animated: true)
    }

    private func updateSelection(_ id: String?, star: Star?) {
        followsSelected = false
        selectedSatellite = nil; renderInput.dynamicMarker = nil; satellitePendingFocus = false
        selectedSmallBody = nil; smallBodyPendingFocus = false
        selectedMeteor = nil
        trajectoryTask?.cancel(); trajectoryTask = nil; trajectoryAnchor = nil; trajectoryObserver = nil; renderInput.dynamicTrail = []
        renderInput.selectedDeepSky = nil
        renderInput.guidanceDeepSky = false
        selectedDefinition = nil
        renderInput.selectedSolarBody = nil
        renderInput.guidanceSolarBody = nil
        renderInput.selectedConstellationID = nil
        renderInput.guidanceConstellationID = nil
        renderInput.selectedStarID = id
        selectedStar = star
        if renderInput.guidanceStarID != id { renderInput.guidanceStarID = nil }
    }

    func select(_ id: String?) async -> Bool {
        selectionTask?.cancel()
        updateSelection(id, star: nil)
        guard let id else { return false }
        let repository = starRepository
        let task = Task { [weak self, repository] in
            do {
                guard let star = try await repository.star(id: id), !Task.isCancelled,
                      let self, self.renderInput.selectedStarID == id else { return false }
                self.updateSelection(id, star: star)
                return true
            } catch { return false }
        }
        selectionTask = task
        return await task.value
    }
    func find(_ star: Star, revealBelow: Bool = false) {
        if let result = observation(for: star) {
            if !result.isAboveHorizon && !display.below {
                guard revealBelow else { pendingBelowHorizonStar = star; return }
                var d = display; d.below = true; setDisplay(d)
                guard display.below else { return }
            }
            selectionTask?.cancel()
            updateSelection(star.id, star: star)
            if tracking.enabled {
                renderInput.guidanceStarID = star.id
                return
            }
            renderInput.guidanceStarID = nil
            resetZoom()
            renderInput.focus = CameraFocus(direction: SIMD3(Float(result.direction.x), Float(result.direction.z), -Float(result.direction.y)), animated: true)
        }
    }
    private struct SolarUpdateKey: Equatable {
        let date: Date
        let observer: ObserverLocation
        let height: Double
    }

    var selectedSolarPosition: SolarSystemPosition? {
        renderInput.solarSystem?.objects.first { $0.body == renderInput.selectedSolarBody }?.position
    }

    var selectedSolarBody: SolarSystemBody? { renderInput.selectedSolarBody }

    func selectSolarBody(_ body: SolarSystemBody) {
        selectionTask?.cancel()
        updateSelection(nil,star:nil)
        renderInput.selectedSolarBody = body
    }

    func findSolarBody(_ body: SolarSystemBody) {
        guard let object = renderInput.solarSystem?.objects.first(where: { $0.body == body }) else { return }
        selectSolarBody(body)
        var preferences = display
        if body == .sun { preferences.sun = true }
        else if body == .moon { preferences.moon = true }
        else { preferences.planets = true }
        if object.direction.y < 0 { preferences.below = true }
        setDisplay(preferences)
        if tracking.enabled { renderInput.guidanceSolarBody = body; return }
        renderInput.focus = CameraFocus(direction: object.direction, animated: true)
    }

    func findSmallBody(_ orbit: SmallBodyOrbit) {
        updateSelection(nil, star: nil)
        selectedSmallBody = orbit
        smallBodyPendingFocus = true
        if let context = observationContext, context.date == time.requestedDate || time.mode == .live { updateSmallBody(context) }
        refreshTrajectory(date: time.requestedDate)
    }
    private func updateSmallBody(_ context: ObservationContext) {
        guard let orbit = selectedSmallBody else { return }
        guard let position = try? orbit.position(context: context, heightMeters: observer.altitudeMeters ?? 0) else {
            renderInput.dynamicMarker = nil; return
        }
        let d = position.direction
        let direction = SIMD3(Float(d.x), Float(d.z), -Float(d.y))
        renderInput.dynamicMarker = SkyDynamicMarker(name: orbit.name, direction: direction)
        if smallBodyPendingFocus {
            smallBodyPendingFocus = false
            if direction.y < 0 { var settings = display; settings.below = true; setDisplay(settings) }
            if !tracking.enabled { renderInput.focus = CameraFocus(direction: direction, animated: true) }
        }
    }
    func findSatellite(_ orbit: SatelliteOrbit) {
        updateSelection(nil, star: nil)
        selectedSatellite = orbit
        satellitePendingFocus = true
        refreshTrajectory(date: time.requestedDate)
        if let context = observationContext, context.date == time.requestedDate || time.mode == .live {
            updateSatellite(context)
        }
    }
    private func refreshTrajectory(date: Date) {
        guard selectedSatellite != nil || selectedSmallBody != nil else { return }
        let site = observer
        if trajectoryObserver == site.location, let anchor = trajectoryAnchor, abs(anchor.timeIntervalSince(date)) < 300 { return }
        trajectoryTask?.cancel()
        renderInput.dynamicTrail = []
        trajectoryAnchor = date; trajectoryObserver = site.location
        if let orbit = selectedSatellite {
            trajectoryTask = Task { [weak self, satellites] in
                guard let positions = try? await satellites.trajectory(orbit: orbit, observer: site, from: date), !Task.isCancelled,
                      let self, self.selectedSatellite?.id == orbit.id else { return }
                self.renderInput.dynamicTrail = positions.map { SIMD3(Float($0.direction.x),Float($0.direction.z),-Float($0.direction.y)) }
            }
        } else if let orbit = selectedSmallBody {
            trajectoryTask = Task { [weak self, smallBodies] in
                guard let positions = try? await smallBodies.trajectory(orbit: orbit, observer: site, from: date), !Task.isCancelled,
                      let self, self.selectedSmallBody?.id == orbit.id else { return }
                self.renderInput.dynamicTrail = positions.map { SIMD3(Float($0.direction.x),Float($0.direction.z),-Float($0.direction.y)) }
            }
        }
    }
    private func updateSatellite(_ context: ObservationContext) {
        guard let orbit = selectedSatellite else { return }
        guard let position = try? orbit.position(at: context.date, observer: context.observer, heightMeters: observer.altitudeMeters ?? 0) else {
            renderInput.dynamicMarker = nil; return
        }
        let d = position.direction
        let direction = SIMD3(Float(d.x), Float(d.z), -Float(d.y))
        renderInput.dynamicMarker = SkyDynamicMarker(name: orbit.name, direction: direction)
        if satellitePendingFocus {
            satellitePendingFocus = false
            if direction.y < 0 {
                var settings = display; settings.below = true; setDisplay(settings)
            }
            if !tracking.enabled { renderInput.focus = CameraFocus(direction: direction, animated: true) }
        }
    }

    func jump(to date: Date, target: ObservationTarget?) {
        pendingTarget = target
        if observationContext?.date == date {
            pendingTarget = nil
            if let target { Task { await self.findTarget(target) } }
        }
        time.seek(date)
    }

    func findTarget(_ target: ObservationTarget) async {
        library.record(target)
        switch target.kind {
        case .star:
            if let star = try? await starRepository.star(id: String(target.id.dropFirst("star:".count))) { find(star, revealBelow: true) }
        case .deepSky:
            if let object = try? await deepSkyRepository?.search(String(target.id.dropFirst("dso:".count))).first(where: { "dso:" + $0.id == target.id }) { findDeepSky(object) }
        case .solarSystem:
            if let body = target.body { findSolarBody(body) }
        case .constellation:
            if let item = renderInput.catalog?.constellations.objects.first(where: { "constellation:" + $0.definition.id == target.id }) { findConstellation(item) }
        case .satellite:
            if let orbit = await satellites.catalog()?.orbits.first(where: { String($0.id) == target.bodyID }) { findSatellite(orbit) }
        case .smallBody:
            if let orbit = await smallBodies.catalog().first(where: { $0.id == target.bodyID }) { findSmallBody(orbit) }
        case .meteor:
            let current = MeteorShower.all.first(where: { "meteor:"+$0.id == target.id })?.target(at: time.date) ?? target
            if let coordinate = current.coordinate, let context = observationContext,
               let position = try? astronomyEngine.observe(coordinate: coordinate, context: context) {
                updateSelection(nil, star: nil)
                selectedMeteor = target
                if !position.isAboveHorizon { var d = display; d.below = true; setDisplay(d) }
                let direction = SIMD3(Float(position.direction.x), Float(position.direction.z), -Float(position.direction.y))
                renderInput.dynamicMarker = SkyDynamicMarker(name: target.name, direction: direction)
                if !tracking.enabled { renderInput.focus = CameraFocus(direction: direction, animated: true) }
            }
        }
    }

    private func commitObservation(_ context: ObservationContext, positions: [SolarSystemPosition]?) {
        observationContext = context
        let m = context.equatorialToLocalTransform
        func world(_ v: SIMD3<Double>) -> SIMD3<Float> { SIMD3(Float(v.x), Float(v.z), -Float(v.y)) }
        var input = renderInput
        input.equatorialToWorld = simd_float3x3(columns: (world(m.columns.0), world(m.columns.1), world(m.columns.2)))
        // Publish a coherent sampled sky. Interpolation would mix different observation instants.
        input.solarSystem = positions.map { SolarSystemRenderState(positions: $0) }
        renderInput = input
        time.commit(context.date)
        updateSatellite(context)
        updateSmallBody(context)
        refreshTrajectory(date: context.date)
        if let target = selectedMeteor,
           let coordinate = (MeteorShower.all.first { "meteor:"+$0.id == target.id }?.target(at: context.date) ?? target).coordinate,
           let position = try? astronomyEngine.observe(coordinate: coordinate, context: context) {
            let d = position.direction; renderInput.dynamicMarker = .init(name: target.name, direction: SIMD3(Float(d.x),Float(d.z),-Float(d.y)))
        }
        renderInput.meteorTargets = MeteorShower.all.filter { $0.active(at: context.date) }.compactMap { $0.target(at: context.date) }
        updateSelectedTracking()
        if let target = pendingTarget { pendingTarget = nil; Task { await self.findTarget(target) } }
    }

    private func requestObservation(date: Date, supersede: Bool = false) {
        let height = observer.altitudeMeters ?? 0
        let key = SolarUpdateKey(date: date, observer: observer.location, height: height)
        guard solarKey != key else { return }
        guard !solarPending || supersede else { return }
        guard let context = try? astronomyEngine.makeObservationContext(observer: key.observer, date: date) else { return }
        solarKey = key
        solarTask?.cancel()
        guard let repository = solarSystemRepository else {
            commitObservation(context, positions: nil)
            return
        }
        if observationContext == nil { commitObservation(context, positions: nil) }
        solarPending = true
        solarTask = Task { [weak self, repository] in
            do {
                let positions = try await repository.positions(context: context, heightMeters: height)
                try Task.checkCancellation()
                guard let self, self.solarKey == key else { return }
                self.solarPending = false
                self.commitObservation(context, positions: positions)
                if self.solarUnavailable { self.solarUnavailable = false }
            } catch {
                guard let self, !Task.isCancelled, self.solarKey == key else { return }
                self.solarPending = false
                self.commitObservation(context, positions: nil)
                if !self.solarUnavailable { self.solarUnavailable = true }
                self.solarKey = nil
            }
        }
    }

    private func requestTimeChange() {
        requestObservation(date: time.sample(), supersede: true)
    }

    func advanceTimeFrame() {
        if time.mode == .live {
            let sample = time.requestedDate
            if abs(sample.timeIntervalSince(time.date)) >= 1 {
                requestObservation(date: sample)
            }
            return
        }
        advancePlayback()
    }

    private func advancePlayback() {
        guard time.mode == .playing else { return }
        // At narrow FOV use a finer cadence; bound work at high rates to sampled, exact ephemerides.
        let rate = Double(time.speed)
        let fov = Double(cameraSession.camera.verticalFieldOfViewDegrees)
        let interval = min(0.5, max(0.10, fov * 0.01 / (rate * 0.0042)))
        let now = ContinuousClock().now
        guard lastPlaybackSample.duration(to: now) >= .seconds(interval), !solarPending else { return }
        lastPlaybackSample = now
        requestObservation(date: time.sample())
    }

    var selectedConstellation: ResolvedConstellation? {
        if let resolved = renderInput.catalog?.constellations.objects.first(where: { $0.definition.id == renderInput.selectedConstellationID }) { return resolved }
        guard let definition = selectedDefinition else { return nil }
        return ResolvedConstellation(definition: definition, range: 0..<0, starIndices: [], anchor: nil, angularRadiusDegrees: 0, missingEndpoints: Set(definition.segments.flatMap { [$0.first, $0.second] }).count, usesFallback: false, artworkDirections: [], artworkStarIndices: [], boundaryVertices: [])
    }
    var hasArtwork: Bool {
        renderInput.catalog?.constellations.objects.contains { item in
            guard let artwork = item.definition.artwork, artwork.anchors.count == 3, item.artworkDirections.count == 3 else { return false }
            return artwork.resourceURL != nil || artwork.astcURL != nil
        } == true
    }
    var hasBoundaries: Bool { renderInput.catalog?.constellations.objects.contains { !$0.boundaryVertices.isEmpty } == true }

    func selectConstellation(_ id: ConstellationID) {
        selectionTask?.cancel()
        updateSelection(nil, star: nil)
        renderInput.selectedConstellationID = id
    }

    func selectConstellation(_ definition: Constellation) {
        selectConstellation(definition.id)
        selectedDefinition = definition
    }

    func mainStars(in item: ResolvedConstellation) -> [RenderStar] {
        guard let catalog = renderInput.catalog else { return [] }
        return item.starIndices.prefix(12).map { catalog.stars[$0] }
    }

    func constellationPosition(_ item: ResolvedConstellation) -> HorizontalCoordinate? {
        guard let anchor = item.anchor else { return nil }
        let direction = renderInput.equatorialToWorld * anchor
        return try? CoordinateConverter.horizontalCoordinate(from: SIMD3<Double>(Double(direction.x), -Double(direction.z), Double(direction.y)))
    }

    func findConstellation(_ item: ResolvedConstellation) {
        guard let anchor = item.anchor else { return }
        selectConstellation(item.definition.id)
        let direction = renderInput.equatorialToWorld * anchor
        if direction.y < 0 && !display.below {
            var preferences = display; preferences.below = true; setDisplay(preferences)
        }
        if tracking.enabled { renderInput.guidanceConstellationID = item.definition.id; return }
        renderInput.focus = CameraFocus(direction: direction, animated: true, angularRadiusDegrees: item.angularRadiusDegrees)
    }

    func cancelBelowHorizonFind() { pendingBelowHorizonStar = nil }
    func revealPendingStar() {
        guard let star = pendingBelowHorizonStar else { return }
        pendingBelowHorizonStar = nil
        find(star, revealBelow: true)
    }
    let capture = SkyCameraCapture()
    var cameraMode: Bool { renderInput.cameraMode }
    func setCameraMode(_ enabled: Bool) {
        renderInput.cameraMode = enabled
        renderInput.cameraFOV = nil
        if enabled {
            stopSelectedTracking()
            renderInput.opticalProfile = nil
            tracking.enable()
        } else { resetZoom(); updateSky() }
    }
    func setCameraFOV(_ fov: Float) {
        guard cameraMode, fov.isFinite, fov > 0 else { return }
        renderInput.cameraFOV = fov
    }
    private(set) var followsSelected = false
    func toggleSelectedTracking() {
        followsSelected.toggle()
        if followsSelected {
            tracking.disable()
            updateSelectedTracking()
        }
    }
    func stopSelectedTracking() { followsSelected = false }
    private func updateSelectedTracking() {
        guard followsSelected, !tracking.enabled, !cameraMode else { return }
        var direction: SIMD3<Float>?
        if let marker = renderInput.dynamicMarker { direction = marker.direction }
        else if let position = selectedSolarPosition {
            direction = SIMD3(Float(position.direction.x),Float(position.direction.z),-Float(position.direction.y))
        } else if let star = selectedStar, let position = observation(for: star) {
            direction = SIMD3(Float(position.direction.x),Float(position.direction.z),-Float(position.direction.y))
        } else if let object = selectedDeepSky, let position = observation(for: object) {
            direction = SIMD3(Float(position.direction.x),Float(position.direction.z),-Float(position.direction.y))
        } else if let anchor = selectedConstellation?.anchor { direction = renderInput.equatorialToWorld * anchor }
        if let direction {
            renderInput.focus = CameraFocus(direction: direction, animated: false)
        }
    }
    private(set) var measuredAngle: Double?
    var measuring: Bool { renderInput.measuring }
    func toggleMeasurement() {
        renderInput.measuring.toggle(); measuredAngle = nil
    }
    func setMeasurement(_ degrees: Double?) { measuredAngle = degrees }
    func setOpticalProfile(_ profile: TelescopeProfile?) {
        if profile != nil && cameraMode { setCameraMode(false) }
        var value = preferences; value.opticalProfileID = profile?.id
        try? save(value)
    }
    func resetZoom() { renderInput.zoomReset = UUID() }
    func resetOrientation() {
        stopSelectedTracking()
        if cameraMode { setCameraMode(false) }
        tracking.disable()
        resetZoom()
        renderInput.focus = CameraFocus(direction: SkyCamera().forward,animated:true)
    }
    func trackTarget(_ target: ObservationTarget) async {
        await findTarget(target)
        guard !cameraMode else { tracking.enable(); return }
        tracking.disable()
        followsSelected = true
        updateSelectedTracking()
    }
    func recenter() {
        stopSelectedTracking()
        if tracking.enabled { tracking.disable() }
        renderInput.guidanceStarID = nil
        renderInput.guidanceConstellationID = nil
        renderInput.guidanceSolarBody = nil
        guard let catalog = renderInput.catalog else { return }
        let candidates: [(SIMD3<Float>, Float)] = catalog.vertices.prefix(512).compactMap { vertex in
            let v = vertex.positionAndMagnitude
            let world = renderInput.equatorialToWorld * SIMD3(v.x,v.y,v.z)
            guard world.y > 0.20, v.w <= Float(display.magnitude) else { return nil }
            return (world, v.w)
        }
        // Select a bright region with nearby real stars, bounded to a small bright subset.
        var best: SIMD3<Float>?
        var bestScore: Float = -.infinity
        for candidate in candidates.prefix(32) where candidate.0.y < 0.97 {
            let neighbors = candidates.filter { simd_dot(candidate.0, $0.0) > cos(Float(22) * .pi / 180) }
            let score = Float(neighbors.count) - candidate.1 * 0.45
            if score > bestScore { bestScore = score; best = candidate.0 }
        }
        renderInput.focus = CameraFocus(direction: best ?? candidates.first?.0 ?? SIMD3(0, 1, 0), animated: true)
    }
    func setDisplay(_ display: SkyDisplayPreferences) {
        var p = self.preferences; p.display = display
        try? save(p)
    }
    private func updateSky() {
        if !cameraMode { renderInput.opticalProfile = library.profiles.first { $0.id == preferences.opticalProfileID } }
        renderInput.milkyWay = display.milkyWay ?? true
        renderInput.atmosphere = display.atmosphere ?? false
        renderInput.refraction = display.refraction ?? false
        renderInput.extinction = Float(display.extinction ?? 0.2)
        renderInput.lightPollution = Float(display.lightPollution ?? 0)
        renderInput.equatorialGrid = display.equatorialGrid ?? false
        renderInput.horizontalGrid = display.horizontalGrid ?? false
        renderInput.ecliptic = display.ecliptic ?? false
        renderInput.celestialEquator = display.celestialEquator ?? false
        renderInput.meridian = display.meridian ?? false
        renderInput.nightVision = display.nightVision ?? false
        renderInput.showsDeepSky = display.deepSky ?? true
        renderInput.showsMeteors = display.meteors ?? true
        renderInput.showsLabels = display.labels
        renderInput.showsStars = display.stars ?? true
        renderInput.showsConstellations = display.constellations ?? true
        renderInput.showsConstellationNames = display.constellationNames ?? true
        renderInput.showsArtwork = display.artwork ?? false
        renderInput.cinematicEffects = display.cinematicEffects ?? true
        renderInput.showsBoundaries = display.boundaries ?? false
        renderInput.constellationOpacity = Float(display.constellationOpacity ?? 0.4)
        renderInput.artworkOpacity = Float(display.artworkOpacity ?? 0.2)
        renderInput.showsHorizon = display.horizon
        renderInput.showsCardinals = display.cardinals
        renderInput.showsBelow = display.below
        renderInput.magnitudeLimit = Float(display.magnitude)
        renderInput.brightness = Float(display.brightness)
        renderInput.showsSun = display.sun ?? true
        renderInput.showsMoon = display.moon ?? true
        renderInput.showsPlanets = display.planets ?? true
        renderInput.showsSolarLabels = display.solarLabels ?? true
        renderInput.showsPlanetGlow = display.planetGlow ?? true
        if solarKey?.observer != observer.location || solarKey?.height != (observer.altitudeMeters ?? 0) {
            requestObservation(date: time.requestedDate, supersede: true)
        }
        tracking.showsPointing = display.pointingInfo ?? true
        tracking.headingOffset = headingOffset
    }


    init(
        repository: any AppPreferencesRepositoryProtocol,
        configuration: AppConfiguration,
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
        let membership = ConstellationMembership(url: Bundle.main.url(forResource: "constellation_data_roman87", withExtension: "dat"))
        self.membership = membership
        let cameraSession = SkyCameraSession(membership: membership)
        self.cameraSession = cameraSession
        self.locationService = locationService
        tracking = SkyTrackingController(session: cameraSession, motion: motionService, location: locationService)
        self.repository = repository
        self.astronomyEngine = astronomyEngine
        self.starRepository = starRepository
        self.constellationRepository = constellationRepository
        self.solarSystemRepository = solarSystemRepository
        self.deepSkyRepository = deepSkyRepository
        self.library = library ?? ObservationLibrary()
        self.satellites = satellites ?? SatelliteRepository(file: nil)
        self.smallBodies = smallBodies ?? SmallBodyRepository(file: nil)
        solarDetails = solarSystemRepository.map { SolarSystemDetailViewModel(repository: $0) }
        self.configuration = configuration
        self.now = now

        let preferences: AppPreferences
        let loadError: PreferencesRepositoryError?
        do {
            preferences = try repository.load() ?? configuration.defaultPreferences
            loadError = nil
        } catch {
            preferences = configuration.defaultPreferences
            loadError = error
        }

        self.preferences = preferences
        preferencesError = loadError
        time = ObservationTimeController(now: now)
        time.onChange = { [weak self] in self?.requestTimeChange() }
        locationService?.onEvent = { [weak self] event in self?.handleLocation(event) }
        updateSky()
    }

    func refreshTime() {
        if time.mode == .live { requestObservation(date: time.requestedDate) }
        else if time.mode == .playing { advancePlayback() }
        if isForeground && automaticLocation && (lastLocationRequest.map { now().timeIntervalSince($0) >= 600 } ?? true) { refreshLocation() }
    }

    /// A low-frequency heartbeat also advances the clock when the sky view is not attached.
    func runClock() async {
        var lastLiveRefresh: ContinuousClock.Instant?
        while !Task.isCancelled {
            if time.mode == .live {
                let instant = ContinuousClock().now
                let interval: Duration = selectedSolarBody == nil && selectedSatellite == nil ? configuration.clockRefreshInterval : .seconds(1)
                if lastLiveRefresh.map({ $0.duration(to: instant) >= interval }) ?? true {
                    refreshTime()
                    lastLiveRefresh = instant
                }
            } else { refreshTime(); lastLiveRefresh = nil }
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
        }
    }

    func setDecorativeStars(_ isVisible: Bool) {
        var preferences = self.preferences
        preferences.showsDecorativeStars = isVisible
        do {
            try save(preferences)
        } catch {
            // A failed write leaves the visible preference consistent with storage.
        }
    }

    func useSavedObserver(_ value: ObserverPreference) throws(ManualLocationError) {
        var current = preferences
        let manual = ObserverPreference(location:value.location,source:.manual,name:value.name,altitudeMeters:value.altitudeMeters,timeZoneIdentifier:value.timeZoneIdentifier)
        current.observer = manual; current.lastManualObserver = manual; current.automaticLocation = false
        do { try save(current); locationService?.stopLocation(); locationStatus = .manual }
        catch { throw .persistence(error) }
    }

    func setManualLocation(latitude: Double, longitude: Double, name: String? = nil, timeZoneIdentifier: String? = nil) throws(ManualLocationError) {
        guard let observer = ObserverLocation(latitude: latitude, longitude: longitude) else {
            throw .invalidCoordinates
        }
        let preference = ObserverPreference(location: observer, source: .manual, name: name, timeZoneIdentifier: timeZoneIdentifier)
        var preferences = self.preferences
        preferences.observer = preference
        preferences.lastManualObserver = preference
        preferences.automaticLocation = false
        do {
            try save(preferences)
            locationService?.stopLocation()
            locationStatus = .manual
        } catch {
            throw .persistence(error)
        }
    }

    func setManualLocation(
        latitudeText: String, longitudeText: String, name: String? = nil, locale: Locale = .current, timeZoneIdentifier: String? = nil
    ) throws(ManualLocationError) {
        let format = FloatingPointFormatStyle<Double>.number.locale(locale).grouping(.never)
        let strategy = FloatingPointParseStrategy(format: format, lenient: false)
        guard let latitude = try? strategy.parse(latitudeText.trimmingCharacters(in: .whitespacesAndNewlines)),
              let longitude = try? strategy.parse(longitudeText.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            throw .invalidCoordinates
        }
        try setManualLocation(latitude: latitude, longitude: longitude, name: name, timeZoneIdentifier: timeZoneIdentifier)
    }

    func setForeground(_ active: Bool) {
        isForeground = active
        if active { subscription.start(); Task { await subscription.refreshEntitlements() } }
        else { subscription.stop() }
        tracking.setForeground(active)
        if active && automaticLocation { refreshLocation() }
        else if !active {
            locationService?.stopLocation()
            time.pauseIfPlaying()
        }
    }

    func useAutomaticLocation() {
        var preferences = self.preferences
        if !automaticLocation { preferences.lastManualObserver = preferences.observer }
        preferences.automaticLocation = true
        if let last = preferences.lastDeviceObserver { preferences.observer = last }
        do { try save(preferences) } catch { return }
        refreshLocation()
    }

    func refreshLocation() {
        guard automaticLocation, isForeground else { return }
        lastLocationRequest = now()
        guard let locationService else { locationStatus = .unavailable; return }
        locationService.requestLocation()
    }

    func setHeadingOffset(_ value: Double) {
        guard value.isFinite else { return }
        var preferences = self.preferences
        preferences.headingOffset = min(180, max(-180, value))
        try? save(preferences)
    }

    private func handleLocation(_ event: LocationEvent) {
        guard automaticLocation else { return }
        switch event {
        case .status(let status): locationStatus = status
        case .fix(let fix):
            var preferences = self.preferences
            let observer = ObserverPreference(location: fix.coordinate, source: fix.reducedAccuracy ? .deviceReducedAccuracy : .device,
                                              altitudeMeters: fix.altitudeMeters, horizontalAccuracyMeters: fix.horizontalAccuracy, timestamp: fix.timestamp)
            preferences.observer = observer
            preferences.lastDeviceObserver = observer
            do {
                try save(preferences)
                locationStatus = fix.reducedAccuracy ? .reduced : .current
                tracking.refreshReferenceFrame()
            } catch { locationStatus = .failed }
        case .name(let name, let timestamp):
            guard observer.timestamp == timestamp else { return }
            var preferences = self.preferences
            preferences.observer.name = name
            preferences.lastDeviceObserver = preferences.observer
            try? save(preferences)
        case .timeZone(let identifier, let timestamp):
            guard observer.timestamp == timestamp, TimeZone(identifier: identifier) != nil else { return }
            var preferences = self.preferences
            preferences.observer.timeZoneIdentifier = identifier
            preferences.lastDeviceObserver = preferences.observer
            try? save(preferences)
        }
    }

    func dismissPreferencesError() {
        preferencesError = nil
    }

    private func save(_ preferences: AppPreferences) throws(PreferencesRepositoryError) {
        do {
            try repository.save(preferences)
            self.preferences = preferences
            updateSky()
            preferencesError = nil
        } catch {
            preferencesError = error
            throw error
        }
    }
}

extension SkyMapViewModel {
    func meteorVisibility(coordinate: EquatorialCoordinate) -> (altitude: Double, dark: Bool)? {
        guard let context = observationContext, let position = try? astronomyEngine.observe(coordinate:coordinate,context:context),
              let sun = renderInput.solarSystem?.objects.first(where: { $0.body == .sun }) else { return nil }
        return (position.altitudeDegrees,position.isAboveHorizon && sun.position.horizontal.altitudeDegrees < -12)
    }
    func calendarEvents(interval: DateInterval, includeDaily: Bool, additionalSatelliteID: String? = nil) async throws -> [AstronomyEvent] {
        let site = observer
        var events = try await planner.calendar(observer: site, interval: interval, includeDaily: includeDaily)
        let favorites = Set(library.favorites.filter { $0.kind == .satellite }.compactMap(\.bodyID))
        if let catalog = await satellites.catalog() {
            for orbit in catalog.orbits where orbit.id == 25544 || favorites.contains(String(orbit.id)) || String(orbit.id) == additionalSatelliteID {
                let start = max(interval.start, orbit.epoch.addingTimeInterval(-7*86400))
                let end = min(interval.end, orbit.epoch.addingTimeInterval(7*86400))
                guard start < end else { continue }
                if let passes = try? await satellites.passes(orbit: orbit, observer: site, interval: DateInterval(start: start, end: end)) {
                    events += passes.map { pass in
                        AstronomyEvent(key: "satellite.\(orbit.id)", title: String(localized: "\(orbit.name) pass"), date: pass.maximum.date, category: .satellite,
                                       target: .init(satellite: orbit), local: true, visible: pass.potentiallyVisible)
                    }
                }
            }
        }
        return events.sorted { $0.date < $1.date }
    }
    func observationCandidates() -> [ObservationTarget] {
        guard let catalog = renderInput.catalog else { return [] }
        var targets: [ObservationTarget] = SolarSystemBody.allCases.filter(\.isPlanet).map(ObservationTarget.init(body:))
        for index in catalog.labelIndices.prefix(464) {
            let vertex = catalog.vertices[index].positionAndMagnitude
            guard let coordinate = try? CoordinateConverter.equatorialCoordinate(from: SIMD3<Double>(Double(vertex.x),Double(vertex.y),Double(vertex.z)),frame:.fk5J2000) else { continue }
            let star = catalog.stars[index]
            targets.append(.init(id:"star:"+star.id,name:star.displayName,kind:.star,coordinate:coordinate,magnitude:star.magnitude))
        }
        targets += renderInput.deepSky.prefix(500).map(ObservationTarget.init(object:))
        for item in catalog.constellations.objects {
            guard let anchor = item.anchor, let coordinate = try? CoordinateConverter.equatorialCoordinate(from: SIMD3<Double>(anchor),frame:.fk5J2000) else { continue }
            targets.append(.init(id:"constellation:"+item.definition.id,name:item.definition.localizedName,kind:.constellation,coordinate:coordinate))
        }
        return targets
    }
}
