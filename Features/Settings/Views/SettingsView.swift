import SwiftUI

struct SettingsView: View {
    let model: SkyMapViewModel
    let onEditLocation: () -> Void
    let onAbout: () -> Void

    var body: some View {
        Form {
            Section {
                Button { model.useAutomaticLocation() } label: {
                    Label(model.automaticLocation ? "Refresh device location" : "Use device location", systemImage: "location.fill")
                }
                LabeledContent("Location mode", value: model.automaticLocation ? String(localized: "Automatic") : String(localized: "Manual location"))
                Button(action: onEditLocation) {
                    HStack {
                        Label("Manual location", systemImage: "location")
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AppColors.secondaryText)
                            .accessibilityHidden(true)
                    }
                }
                .accessibilityIdentifier("editLocationButton")
                LabeledContent(
                    "Latitude",
                    value: model.state.observer.location.latitude.formatted(.number.precision(.fractionLength(4))) + "°"
                )
                LabeledContent(
                    "Longitude",
                    value: model.state.observer.location.longitude.formatted(.number.precision(.fractionLength(4))) + "°"
                )
                if let altitude = model.state.observer.altitudeMeters {
                    LabeledContent("Observer altitude", value: altitude.formatted(.number.precision(.fractionLength(0))) + " m")
                }
                if let accuracy = model.state.observer.horizontalAccuracyMeters {
                    LabeledContent("Horizontal accuracy", value: accuracy.formatted(.number.precision(.fractionLength(0))) + " m")
                }
            } header: {
                Text("Observer")
            } footer: {
                Text("Observer coordinates are saved on this device.")
            }

            Section("Sky display") {
                Toggle("Cinematic effects", isOn: Binding(get: { model.display.cinematicEffects ?? true }, set: { value in
                    var d = model.display; d.cinematicEffects = value; model.setDisplay(d)
                }))
                Toggle("Show stars", isOn: Binding(get: { model.display.stars ?? true }, set: { value in
                    var d = model.display; d.stars = value; model.setDisplay(d)
                }))
                Toggle("Star labels", isOn: displayBinding(\.labels))
                Toggle("Constellation lines", isOn: Binding(get: { model.display.constellations ?? true }, set: { value in
                    var d = model.display; d.constellations = value; model.setDisplay(d)
                }))
                Toggle("Constellation names", isOn: Binding(get: { model.display.constellationNames ?? true }, set: { value in
                    var d = model.display; d.constellationNames = value; model.setDisplay(d)
                }))
                LabeledContent("Line opacity", value: (model.display.constellationOpacity ?? 0.4).formatted(.percent.precision(.fractionLength(0))))
                Slider(value: Binding(get: { model.display.constellationOpacity ?? 0.4 }, set: { value in
                    var d = model.display; d.constellationOpacity = value; model.setDisplay(d)
                }), in: 0.05...1)
                if model.hasArtwork {
                    Toggle("Constellation artwork", isOn: Binding(get: { model.display.artwork ?? false }, set: { value in
                        var d = model.display; d.artwork = value; model.setDisplay(d)
                    }))
                    LabeledContent("Artwork opacity", value: (model.display.artworkOpacity ?? 0.2).formatted(.percent.precision(.fractionLength(0))))
                    Slider(value: Binding(get: { model.display.artworkOpacity ?? 0.2 }, set: { value in
                        var d = model.display; d.artworkOpacity = value; model.setDisplay(d)
                    }), in: 0.05...1)
                }
                if model.hasBoundaries {
                    Toggle("Constellation boundaries", isOn: Binding(get: { model.display.boundaries ?? false }, set: { value in
                        var d = model.display; d.boundaries = value; model.setDisplay(d)
                    }))
                }
                Toggle("Show horizon", isOn: displayBinding(\.horizon))
                Toggle("Cardinal directions", isOn: displayBinding(\.cardinals))
                Toggle("Show below-horizon sky", isOn: displayBinding(\.below))
                LabeledContent("Star brightness", value: model.display.brightness.formatted(.number.precision(.fractionLength(1))))
                Slider(value: displayBinding(\.brightness), in: 0.3...2)
                LabeledContent("Limiting magnitude", value: model.display.magnitude >= 25 ? String(localized: "All stars") : model.display.magnitude.formatted(.number.precision(.fractionLength(1))))
                Slider(value: displayBinding(\.magnitude), in: 0...25, step: 0.5)
            }
            Section("Sky layers") {
                Toggle("Milky Way", isOn: layerBinding(\.milkyWay, defaultValue: true))
                Toggle("Atmospheric model", isOn: layerBinding(\.atmosphere))
                Toggle("Atmospheric refraction", isOn: layerBinding(\.refraction))
                if model.display.atmosphere == true {
                    LabeledContent("Extinction (mag/airmass)", value: (model.display.extinction ?? 0.2).formatted())
                    Slider(value: Binding(get: { model.display.extinction ?? 0.2 }, set: { var d = model.display; d.extinction = $0; model.setDisplay(d) }), in: 0...1)
                    LabeledContent("Light pollution estimate", value: (model.display.lightPollution ?? 0).formatted(.percent))
                    Slider(value: Binding(get: { model.display.lightPollution ?? 0 }, set: { var d = model.display; d.lightPollution = $0; model.setDisplay(d) }), in: 0...1)
                }
                Toggle("Equatorial grid (J2000)", isOn: layerBinding(\.equatorialGrid))
                Toggle("Horizontal grid", isOn: layerBinding(\.horizontalGrid))
                Toggle("Ecliptic (J2000)", isOn: layerBinding(\.ecliptic))
                Toggle("Celestial equator (J2000)", isOn: layerBinding(\.celestialEquator))
                Toggle("Meridian", isOn: layerBinding(\.meridian))
                Toggle("Night vision", isOn: layerBinding(\.nightVision))
                Toggle("Deep sky objects", isOn: layerBinding(\.deepSky, defaultValue: true))
                Toggle("Meteor radiants", isOn: layerBinding(\.meteors, defaultValue: true))
            }
            Section("Solar system") {
                Toggle("Show Sun",isOn:solarBinding(\.sun))
                Toggle("Show Moon",isOn:solarBinding(\.moon))
                Toggle("Show Planets",isOn:solarBinding(\.planets))
                Toggle("Solar System Labels",isOn:solarBinding(\.solarLabels))
                Toggle("Planet Glow",isOn:solarBinding(\.planetGlow))
            }
            Section("Motion tracking") {
                Button("Reset orientation",action:model.resetOrientation)
                Toggle("Pointing information", isOn: Binding(get: { model.display.pointingInfo ?? true }, set: { value in
                    var display = model.display; display.pointingInfo = value; model.setDisplay(display)
                }))
                LabeledContent("Heading offset", value: model.headingOffset.formatted(.number.precision(.fractionLength(0))) + "°")
                Slider(value: Binding(get: { model.headingOffset }, set: { model.setHeadingOffset($0) }), in: -180...180, step: 1)
                Button("Reset heading calibration") { model.setHeadingOffset(0) }
                Text("Adjust the heading offset using a known direction if compass alignment is inaccurate.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Information") {
                NavigationLink("Scientific data") { ScientificDataView(model: model) }
                NavigationLink("Subscription") { SubscriptionView(model: model.subscription) }
                Button(action: onAbout) {
                    HStack {
                        Label("About SkyExplorer", systemImage: "info.circle")
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AppColors.secondaryText)
                            .accessibilityHidden(true)
                    }
                }
                .accessibilityIdentifier("aboutButton")
            }

            if model.state.preferencesError != nil {
                Section {
                    Text("Preferences could not be loaded or saved.")
                        .foregroundStyle(.orange)
                    Button("Dismiss") { model.dismissPreferencesError() }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(AppColors.background.ignoresSafeArea())
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
    }
    private func layerBinding(_ key: WritableKeyPath<SkyDisplayPreferences, Bool?>, defaultValue: Bool = false) -> Binding<Bool> {
        Binding(get: { model.display[keyPath: key] ?? defaultValue }, set: { value in
            var display = model.display; display[keyPath: key] = value; model.setDisplay(display)
        })
    }
    private func solarBinding(_ key: WritableKeyPath<SkyDisplayPreferences,Bool?>) -> Binding<Bool> {
        Binding(get:{ model.display[keyPath:key] ?? true },set:{ value in
            var preferences = model.display; preferences[keyPath:key] = value; model.setDisplay(preferences)
        })
    }
    private func displayBinding<T>(_ key: WritableKeyPath<SkyDisplayPreferences, T>) -> Binding<T> {
        Binding(get: { model.display[keyPath: key] }, set: { value in
            var display = model.display
            display[keyPath: key] = value
            model.setDisplay(display)
        })
    }
}
