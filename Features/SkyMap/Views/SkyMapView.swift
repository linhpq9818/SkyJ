import SwiftUI

struct SkyMapView: View {
    let model: SkyMapViewModel
    let coordinator: SkyMapCoordinator
    var isVisible = true
    var cameraVisible = true
    @State private var showsTimeTravel = false
    @State private var cameraFailure: LocalizedStringKey?
    @AppStorage("skyCameraOverlayOpacity") private var cameraOpacity = 0.85
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    private var cameraActive: Bool { model.cameraMode && isVisible && cameraVisible && scenePhase == .active }

    private var timePanelVisible: Bool { showsTimeTravel && !model.cameraMode }
    private var timePanelBinding: Binding<Bool> {
        Binding(get: { timePanelVisible }, set: { showsTimeTravel = $0 && !model.cameraMode })
    }

    var body: some View {
        ZStack {
            AppColors.background.ignoresSafeArea()
            if model.cameraMode {
                CameraPreview(capture: model.capture, onProjection: model.setCameraFOV).ignoresSafeArea()
            }
            SkyRenderingLayer(model: model, coordinator: coordinator, isVisible: isVisible, showsTimeTravel: timePanelVisible)
                .opacity(model.cameraMode ? cameraOpacity : 1)
            VStack {
                HStack(alignment: .top) {
                    Button(action: coordinator.editLocation) {
                        VStack(alignment: .leading, spacing: 4) {
                            Label(observerTitle, systemImage: model.automaticLocation ? "location.fill" : "location")
                                .font(.subheadline.weight(.semibold)).lineLimit(1)
                            if model.automaticLocation { Text(locationStatus).font(.caption).foregroundStyle(AppColors.secondaryText).lineLimit(2) }
                            ObservationTimeLabel(time: model.time, zone: model.timeZone)
                        }.padding(12).appGlassSurface()
                    }.buttonStyle(.plain).accessibilityIdentifier("locationButton")
                    Spacer()
                    AppIconButton(title: "Camera mode", symbol: model.cameraMode ? "camera.fill" : "camera", action: { model.setCameraMode(!model.cameraMode) })
                    AppIconButton(title: "Search", symbol: "magnifyingglass", action: coordinator.showSearch).accessibilityIdentifier("searchButton")
                    AppIconButton(title: "Settings", symbol: "gearshape", action: coordinator.showSettings).accessibilityIdentifier("settingsButton")
                }
                SkyTrackingOverlay(tracking: model.tracking, showsPointing: model.display.pointingInfo ?? true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Spacer()
                if model.cameraMode {
                    switch model.capture.status {
                    case .requesting: ProgressView("Starting camera…").padding().appGlassSurface()
                    default: EmptyView()
                    }
                    if !model.tracking.enabled { Text("Enable motion tracking to align the camera").font(.caption).padding().appGlassSurface() }
                    VStack(spacing: 4) {
                        Text("Overlay opacity").font(.caption)
                        Slider(value: $cameraOpacity, in: 0.15...1).accessibilityLabel("Overlay opacity")
                        Text("Heading offset").font(.caption)
                        Slider(value: Binding(get: { model.headingOffset }, set: { model.setHeadingOffset($0) }), in: -180...180, step: 1).accessibilityLabel("Heading offset")
                    }.padding(10).appGlassSurface()
                }
                if model.loading { ProgressView("Loading stars…").padding().appGlassSurface() }
                if model.solarUnavailable { Text("Solar system positions unavailable").font(.caption).padding(8).appGlassSurface() }
                if model.deepSkyError { VStack { Text("Deep sky catalog unavailable"); Button("Try again") { Task { await model.loadCatalog() } } }.padding().appGlassSurface() }
                if model.catalogError { VStack { Text("Catalog unavailable"); Button("Try again") { Task { await model.loadCatalog() } } }.padding().appGlassSurface() }
                Spacer()
                if !model.renderInput.dynamicTrail.isEmpty { Text("Predicted local trajectory").font(.caption).padding(6).appGlassSurface() }
                if model.measuring {
                    VStack {
                        if let angle = model.measuredAngle { Text("Angular distance: \(angle.formatted(.number.precision(.fractionLength(2))))°") }
                        else { Text("Tap two sky positions to measure their separation") }
                        Button("Done", action: model.toggleMeasurement)
                    }.padding(10).appGlassSurface()
                }
                if !model.cameraMode {
                    CollapsedTimeStatus(time: model.time, expanded: timePanelVisible)
                }
                SkySelectedObjectBar(model: model, coordinator: coordinator)
                if !model.cameraMode && (model.selectedStar != nil || model.selectedSolarBody != nil || model.selectedConstellation != nil || model.selectedDeepSky != nil || model.selectedSatellite != nil || model.selectedSmallBody != nil || model.selectedMeteor != nil) {
                    Button(model.followsSelected ? "Stop object tracking" : "Track selected object", action: model.toggleSelectedTracking).font(.caption).padding(8).appGlassSurface()
                }
                if showsTimeTravel {
                    TimeTravelPanel(time: model.time, zone: model.timeZone)
                        .allowsHitTesting(timePanelVisible)
                        .accessibilityHidden(!timePanelVisible)
                        .transition(.opacity)
                }
                HStack(spacing: 8) {
                    Button { model.stopSelectedTracking(); if model.cameraMode { model.tracking.enable() } else { model.tracking.toggle() } } label: {
                        Image(systemName: model.tracking.enabled ? "location.north.circle.fill" : "location.north.circle")
                            .font(.title2)
                            .foregroundStyle(model.tracking.enabled ? AppColors.accentBlue : AppColors.primaryText)
                            .frame(width: AppSpacing.minimumTouchTarget, height: AppSpacing.minimumTouchTarget)
                            .appGlassSurface(cornerRadius: AppCornerRadius.circle)
                    }.buttonStyle(.plain).accessibilityLabel(model.tracking.enabled ? Text("Disable tracking") : Text("Enable tracking"))
                    if !model.cameraMode {
                        AppIconButton(title: "Recenter", symbol: "location.north.line", action: model.recenter)
                        AppIconButton(title: "Reset zoom", symbol: "minus.magnifyingglass", action: model.resetZoom)
                    }
                    AppIconButton(title: "Measure angle", symbol: "ruler", action: model.toggleMeasurement)
                    AppIconButton(title: "Observation tools", symbol: "calendar", action: coordinator.showObservations)
                    if !model.cameraMode {
                        SkyTimeControl(time: model.time, expanded: timePanelBinding)
                    }
                }
            }.padding(16)
            }
        .colorMultiply(model.display.nightVision == true ? Color(red: 1, green: 0.12, blue: 0.12) : .white)
        .toolbar(.hidden, for: .navigationBar)
        .onChange(of: model.cameraMode, initial: true) { _, enabled in
            guard enabled else { return }
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) {
                showsTimeTravel = false
            }
        }
        .onChange(of: model.capture.status) { _, status in
            guard cameraActive, status == .denied || status == .unavailable else { return }
            cameraFailure = status == .denied ? "Camera permission denied" : "Camera unavailable"
            model.setCameraMode(false)
        }
        .alert(cameraFailure ?? "Camera unavailable", isPresented: Binding(
            get: { cameraFailure != nil }, set: { if !$0 { cameraFailure = nil } }
        )) {
            Button("OK", role: .cancel) { cameraFailure = nil }
        }
        .task(id: cameraActive) {
            if cameraActive { await model.capture.run() } else { await model.capture.stop() }
        }
        .onDisappear { Task { await model.capture.stop() } }

    }
    private var observerTitle: String {
        let observer = model.observer
        return switch observer.source {
        case .defaultLocation: String(localized: "Greenwich · Manual")
        case .manual: observer.name ?? String(localized: "Manual location")
        case .device, .deviceReducedAccuracy:
            observer.name ?? "\(observer.location.latitude.formatted(.number.precision(.fractionLength(3))))°, \(observer.location.longitude.formatted(.number.precision(.fractionLength(3))))°"
        }
    }

    private var locationStatus: LocalizedStringKey {
        switch model.locationStatus {
        case .manual: "Saved observer"
        case .requesting: "Locating…"
        case .current: "GPS observer"
        case .reduced: "Approximate location"
        case .denied: "Location permission denied · Saved observer"
        case .restricted: "Location restricted · Saved observer"
        case .unavailable: "Location unavailable · Saved observer"
        case .failed: "Location update failed · Saved observer"
        }
    }

}

/// Separately observed overlay so high-frequency pointing updates never invalidate SkyMapView.
private struct SkyTrackingOverlay: View {
    let tracking: SkyTrackingController
    let showsPointing: Bool

    var body: some View {
        if tracking.enabled || tracking.status == .unavailable {
            VStack(alignment: .leading, spacing: 3) {
                Text(trackingTitle).font(.caption.weight(.semibold))
                if let pointing = tracking.pointing, tracking.enabled, showsPointing {
                    HStack(spacing: 8) {
                        if let azimuth = pointing.azimuth {
                            Text(compassDirection(azimuth))
                            Text("Az \(azimuth.formatted(.number.precision(.fractionLength(0))))°")
                        }
                        Text("Alt \(pointing.altitude.formatted(.number.precision(.fractionLength(0))))°")
                    }.font(.caption.monospacedDigit()).foregroundStyle(AppColors.secondaryText)
                }
                if tracking.status == .unreliable {
                    Text("Move the device in a figure eight away from metal and magnets.")
                        .font(.caption2).foregroundStyle(.orange)
                }
            }.padding(9).appGlassSurface()
        }
    }

    private var trackingTitle: LocalizedStringKey {
        switch tracking.status {
        case .manual: "Manual navigation"
        case .acquiring: "Acquiring orientation…"
        case .trueNorth: "Tracking · True north"
        case .correctedMagnetic: "Tracking · Corrected magnetic north"
        case .magnetic: "Tracking · Magnetic north (approximate)"
        case .unreliable: "Heading accuracy is low"
        case .unavailable: "Motion tracking unavailable"
        }
    }

    private func compassDirection(_ azimuth: Double) -> LocalizedStringKey {
        let directions: [LocalizedStringKey] = ["North", "Northeast", "East", "Southeast", "South", "Southwest", "West", "Northwest"]
        return directions[Int((azimuth + 22.5) / 45) % 8]
    }
}

private struct SkyRenderingLayer: View {
    let model: SkyMapViewModel
    let coordinator: SkyMapCoordinator
    let isVisible: Bool
    let showsTimeTravel: Bool
    @Environment(\.scenePhase) private var scenePhase
    var body: some View {
        MetalSkyView(input: model.renderInput, session: model.cameraSession, tracking: model.tracking, active: scenePhase == .active && isVisible, playbackActive: model.time.mode == .playing || (model.time.mode == .live && showsTimeTravel), onPlaybackFrame: model.advanceTimeFrame, onMeasurement: model.setMeasurement, onManualPan: model.stopSelectedTracking, onDynamicSelection: {
                if model.selectedSatellite != nil { coordinator.showSatelliteDetails() }
                else if model.selectedSmallBody != nil { coordinator.showSmallBodyDetails() }
                else if model.selectedMeteor != nil { coordinator.showMeteorDetails() }
            }, onMeteorSelection: { target in
                Task { await model.findTarget(target); coordinator.showMeteorDetails() }
            }, onSelection: { id in
                Task {
                    if await model.select(id), model.selectedStar?.id == id { coordinator.showStarDetails() }
                }
            }, onConstellationSelection: { id in
                model.selectConstellation(id); coordinator.showConstellationDetails()
            }, onDeepSkySelection: { object in
                model.selectDeepSky(object); coordinator.showDeepSkyDetails()
            }, onSolarSelection: { body in
                model.selectSolarBody(body); coordinator.showSolarSystemDetails()
            }).ignoresSafeArea()
                .accessibilityLabel("Interactive sky map")
                .accessibilityHint("Drag to explore, pinch to zoom, or use Search to find a star.")
    }
}

private struct SkySelectedObjectBar: View {
    let model: SkyMapViewModel
    let coordinator: SkyMapCoordinator
    var body: some View {
                        if let star = model.selectedStar {
                    Button { coordinator.showStarDetails() } label: {
                        HStack { VStack(alignment: .leading) { Text(star.displayName).font(.headline); if let position = model.selectedObservation { Text("Alt \(position.altitudeDegrees.formatted(.number.precision(.fractionLength(1))))°").font(.caption).foregroundStyle(.secondary) } }; Spacer(); Image(systemName: "chevron.up") }.padding(12).appGlassSurface()
                    }.buttonStyle(.plain)
                }
                if let target = model.selectedMeteor {
                    Button { coordinator.showMeteorDetails() } label: {
                        HStack { Text(target.name); Spacer(); Image(systemName: "chevron.up") }.padding(12).appGlassSurface()
                    }.buttonStyle(.plain)
                }
                if let orbit = model.selectedSmallBody {
                    Button { coordinator.showSmallBodyDetails() } label: {
                        HStack { Text(orbit.name); Spacer(); Image(systemName: "chevron.up") }.padding(12).appGlassSurface()
                    }.buttonStyle(.plain)
                }
                if let orbit = model.selectedSatellite {
                    Button { coordinator.showSatelliteDetails() } label: {
                        HStack { Text(orbit.name); Spacer(); Image(systemName: "chevron.up") }.padding(12).appGlassSurface()
                    }.buttonStyle(.plain)
                }
                if let object = model.selectedDeepSky {
                    Button { coordinator.showDeepSkyDetails() } label: {
                        HStack { Text(object.title).font(.headline); Spacer(); Image(systemName: "chevron.up") }.padding(12).appGlassSurface()
                    }.buttonStyle(.plain)
                }
                if let body = model.selectedSolarBody {
                    Button { coordinator.showSolarSystemDetails() } label: {
                        HStack { Text(body.localizedName).font(.headline); Spacer(); Image(systemName:"chevron.up") }.padding(12).appGlassSurface()
                    }.buttonStyle(.plain)
                }
                if let item = model.selectedConstellation {
                    Button { coordinator.showConstellationDetails() } label: {
                        HStack { Text(item.definition.localizedName).font(.headline); Spacer(); Image(systemName: "chevron.up") }.padding(12).appGlassSurface()
                    }.buttonStyle(.plain)
                }

    }
}

private struct SkyTimeControl: View {
    let time: ObservationTimeController
    @Binding var expanded: Bool
    var body: some View {
        Button { expanded.toggle() } label: {
            Image(systemName: "clock.arrow.circlepath")
                .font(.title2)
                .foregroundStyle(time.mode == .live ? AppColors.primaryText : AppColors.accentBlue)
                .frame(width: AppSpacing.minimumTouchTarget, height: AppSpacing.minimumTouchTarget)
                .appGlassSurface(cornerRadius: AppCornerRadius.circle)
        }.buttonStyle(.plain).accessibilityLabel("Time Travel")
    }
}

private struct CollapsedTimeStatus: View {
    let time: ObservationTimeController
    let expanded: Bool
    var body: some View {
        if !expanded && time.mode != .live {
            HStack {
                Spacer()
                Button("Now", action: time.returnToNow)
                    .font(.subheadline.weight(.semibold)).padding(10).appGlassSurface()
            }
        }
    }
}
