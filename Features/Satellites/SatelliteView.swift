import SwiftUI
import AstronomyEngine
import UniformTypeIdentifiers
import Charts

struct SatelliteView: View {
    let model: SkyMapViewModel
    let onFind: (SatelliteOrbit) -> Void
    @State private var catalog: SatelliteCatalog?
    @State private var query = ""
    @State private var loading = false
    @State private var error: String?
    @State private var downloadProgress = CatalogDownloadProgress()
    @State private var group = "stations"
    @State private var importing = false
    @State private var request: Task<Void,Never>?
    var body: some View {
        List {
            Section {
                if let catalog { LabeledContent("Last update", value: catalog.downloaded.formatted()) }
                Picker("Satellite catalog", selection: $group) {
                    Text("Space stations").tag("stations")
                    Text("Bright satellites").tag("visual")
                }
                Button("Update orbital elements") { request = Task { await refresh() } }.disabled(loading)
                Button("Import OMM JSON") { importing = true }.disabled(loading)
                if loading { Button("Cancel download") { request?.cancel() } }
                if loading { if let value = downloadProgress.fraction { ProgressView(value:value) } else { ProgressView() } }
                if let error { Text(error).foregroundStyle(.orange) }
                if catalog == nil && !loading { Text("Download orbital elements to track satellites.") }
                Text("CelesTrak GP · Vallado SGP4 · Predictions limited to seven days from epoch.").font(.caption)
            }
            ForEach((catalog?.orbits ?? []).filter { query.isEmpty || $0.name.localizedStandardContains(query) || String($0.id).contains(query) }) { orbit in
                NavigationLink {
                    SatelliteDetailView(model: model, orbit: orbit, onFind: onFind)
                } label: {
                    VStack(alignment: .leading) {
                        Text(orbit.name)
                        Text("NORAD \(orbit.id)").font(.caption)
                        if orbit.ageDays(at: model.time.date) > 2 { Text("Orbital elements may be stale").font(.caption).foregroundStyle(.orange) }
                    }
                }
            }
        }.navigationTitle("Satellites").searchable(text: $query)
            .task { catalog = await model.satellites.catalog() }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
                do {
                    let url = try result.get()
                    let accessing = url.startAccessingSecurityScopedResource()
                    defer { if accessing { url.stopAccessingSecurityScopedResource() } }
                    guard (try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) <= 2_000_000 else { throw SatelliteError.invalidCatalog }
                    let data = try Data(contentsOf: url)
                    request = Task {
                        do { catalog = try await model.satellites.importCatalog(data); error = nil }
                        catch { self.error = error.localizedDescription }
                    }
                } catch { self.error = error.localizedDescription }
            }
            .onDisappear { request?.cancel() }
    }
    private func refresh() async {
        loading = true
        error = nil
        downloadProgress.reset()

        do {
            catalog = try await model.satellites.refresh(
                group: group,
                progress: { [downloadProgress] value in
                    downloadProgress.report(value)
                }
            )
        } catch let refreshError {
            error = refreshError.localizedDescription
            catalog = await model.satellites.catalog()
        }

        loading = false
    }
}

struct SatelliteDetailView: View {
    let model: SkyMapViewModel
    let orbit: SatelliteOrbit
    let onFind: (SatelliteOrbit) -> Void
    private var position: SatellitePosition? {
        try? orbit.position(at: model.time.date, observer: model.observer.location, heightMeters: model.observer.altitudeMeters ?? 0)
    }
    @State private var passes: [SatellitePass] = []
    @State private var trajectory: [SatellitePosition] = []
    @AppStorage("reminderLeadMinutes") private var lead = 30
    @State private var loading = false
    @State private var failed = false
    private struct PassKey: Equatable { let observer: ObserverPreference; let bucket: Int }
    var body: some View {
        Form {
            Section("Orbital elements") {
                LabeledContent("NORAD", value: String(orbit.id))
                LabeledContent("Epoch", value: orbit.epoch.formatted())
                LabeledContent("Inclination", value: orbit.inclination.formatted() + "°")
                LabeledContent("Orbits per day", value: orbit.meanMotion.formatted())
                if orbit.ageDays(at: model.time.date) > 2 { Text("Orbital elements may be stale").foregroundStyle(.orange) }
            }
            if let position {
                Section("Current position") {
                    LabeledContent("Altitude", value: position.altitude.formatted(.number.precision(.fractionLength(1))) + "°")
                    if let azimuth = position.azimuth { LabeledContent("Azimuth", value: azimuth.formatted(.number.precision(.fractionLength(1))) + "°") }
                    LabeledContent("Distance", value: position.distance.formatted(.number.precision(.fractionLength(1))) + " km")
                    Text(position.illuminated ? "Sunlit" : "In Earth shadow")
                    Text(position.potentiallyVisible ? "Potentially visible" : "Visual observability unlikely")
                    Button("Find in Sky") { onFind(orbit) }
                }
            }
            ObservationTargetActions(model: model, target: .init(satellite: orbit))
            if !trajectory.isEmpty {
                Section("Orbital trajectory · next 90 minutes") {
                    Chart {
                        ForEach(trajectory,id: \.date) { value in LineMark(x:.value("Time",value.date),y:.value("Altitude",value.altitude)) }
                        RuleMark(y:.value("Horizon",0)).foregroundStyle(.secondary)
                    }.chartYScale(domain: -90...90).frame(height: 160)
                }
            }
            Section("Upcoming passes · next 24 hours") {
                ReminderLeadPicker(lead:$lead)
                if loading { ProgressView() }
                if failed { Text("Prediction unavailable for this time or orbital epoch") }
                if !loading && !failed && passes.isEmpty { Text("No passes in this interval") }
                ForEach(passes) { pass in
                    VStack(alignment: .leading) {
                        LabeledContent(pass.beginsBeforeInterval ? "Already above horizon" : "Rise", value: ObserverDateFormat.string(pass.rise,zone:model.timeZone))
                        LabeledContent(pass.endsAfterInterval ? "Still above horizon" : "Set", value: ObserverDateFormat.string(pass.set,zone:model.timeZone))
                        LabeledContent("Maximum elevation", value: pass.maximum.altitude.formatted(.number.precision(.fractionLength(1))) + "°")
                        Text(pass.potentiallyVisible ? "Potentially visible" : "Visual observability unlikely").font(.caption)
                        Button("Jump to pass") { model.time.seek(pass.maximum.date); onFind(orbit) }
                        Button("Schedule reminder") {
                            Task {
                                let event = AstronomyEvent(key: "satellite.\(orbit.id)", title: orbit.name, date: pass.maximum.date, category: .satellite, target: .init(satellite: orbit), local: true, visible: pass.potentiallyVisible)
                                await model.reminders.schedule(id: "sat-\(orbit.id)-\(Int(pass.rise.timeIntervalSince1970))",title:orbit.name,date:event.date,leadMinutes:lead,target:event.target,event:event)
                            }
                        }
                        Button("Cancel reminder") { model.reminders.cancel(id: "sat-\(orbit.id)-\(Int(pass.rise.timeIntervalSince1970))") }
                    }
                }
            }
            Text("Approximate TEME propagation, WGS84 observer, cylindrical Earth shadow. Brightness and weather are unknown.").font(.caption)
        }.navigationTitle(orbit.name)
            .task(id: PassKey(observer: model.observer, bucket: Int(model.time.date.timeIntervalSince1970/1800))) {
                loading = true; failed = false
                let date = model.time.date
                do {
                    let end = min(date.addingTimeInterval(86400), orbit.epoch.addingTimeInterval(7*86400))
                    guard end > date else { throw SatelliteError.stale }
                    trajectory = try await model.satellites.trajectory(orbit: orbit, observer: model.observer, from: date)
                    passes = try await model.satellites.passes(orbit: orbit, observer: model.observer, interval: DateInterval(start: date, end: end))
                    loading = false
                } catch is CancellationError {} catch { failed = true; loading = false }
            }
    }
}
