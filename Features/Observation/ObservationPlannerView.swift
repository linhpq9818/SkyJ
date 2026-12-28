import SwiftUI
import Charts

struct ObservationPlannerView: View {
    let model: SkyMapViewModel
    let target: ObservationTarget
    @State private var date: Date
    @State private var notes = ""
    @State private var selectedLocation: Int?
    @State private var report: VisibilityReport?
    @State private var failed = false
    @State private var loading = false
    @State private var saved = false

    init(model: SkyMapViewModel, target: ObservationTarget, initialDate: Date? = nil) {
        self.model = model; self.target = target; _date = State(initialValue: initialDate ?? model.time.date)
    }
    private var observer: ObserverPreference {
        if let selectedLocation, model.library.locations.indices.contains(selectedLocation) { return model.library.locations[selectedLocation] }
        return model.observer
    }
    private var zone: TimeZone { observer.timeZoneIdentifier.flatMap(TimeZone.init(identifier:)) ?? model.timeZone }
    private var day: DateInterval? {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = zone
        return calendar.dateInterval(of: .day, for: date)
    }
    private struct Key: Equatable { let day: DateInterval?; let observer: ObserverPreference }
    var body: some View {
        Form {
            Section("Observation planner") {
                DatePicker("Date", selection: $date, in: ObservationTimeController.limits, displayedComponents: [.date, .hourAndMinute])
                Picker("Observer", selection: $selectedLocation) {
                    Text("Current observer").tag(nil as Int?)
                    ForEach(Array(model.library.locations.enumerated()), id: \.offset) { index, location in
                        Text(location.name ?? "\(location.location.latitude), \(location.location.longitude)").tag(Optional(index))
                    }
                }
                Text(observer.name ?? zone.identifier)
                if loading { ProgressView() }
                else if failed { Text("Visibility unavailable") }
                else if let report {
                    Chart {
                        ForEach(report.samples,id: \.date) { sample in LineMark(x:.value("Time",sample.date),y:.value("Altitude",sample.altitude)) }
                        RuleMark(y:.value("Horizon",0)).foregroundStyle(.secondary)
                    }.chartYScale(domain: -90...90).frame(height: 180)
                    if let maximum = report.maximum {
                        LabeledContent("Sampled maximum altitude", value: maximum.altitude.formatted(.number.precision(.fractionLength(1))) + "°")
                        LabeledContent("Approximate transit", value: ObserverDateFormat.string(maximum.date,zone:zone,dateStyle:.none))
                    }
                    if let day {
                        if report.aboveHorizon.isEmpty { Text("Object never rises during this day") }
                        else if report.aboveHorizon.count == 1 && report.aboveHorizon.first == day { Text("Object remains above the horizon all day") }
                        if report.darkness.isEmpty { Text("No astronomical darkness on this day") }
                        else if report.darkness.count == 1 && report.darkness.first == day { Text("Astronomical darkness all day") }
                    }
                    windows("Above horizon", report.aboveHorizon)
                    windows("Astronomical darkness", report.darkness)
                    windows("Recommended windows", report.recommended)
                    if let sample = report.samples.min(by: { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }) {
                        LabeledContent("Moon illumination", value: sample.moonIllumination.formatted(.percent))
                        LabeledContent("Moon altitude", value: sample.moonAltitude.formatted(.number.precision(.fractionLength(1))) + "°")
                        LabeledContent("Moon separation", value: sample.moonSeparationDegrees.formatted(.number.precision(.fractionLength(1))) + "°")
                    }
                    Text(target.kind == .satellite ? "Geometric visibility, sampled every 30 seconds. Weather and local obstructions are unknown." : "Geometric visibility, sampled every ten minutes. Weather and local obstructions are unknown.").font(.caption)
                }
            }
            Section("Observation session") {
                TextField("Observation notes", text: $notes, axis: .vertical)
                Button("Save observation session") {
                    model.library.saveSession(ObservationSession(target: target, date: date, observer: observer, notes: notes))
                    saved = true
                }
                if saved { Text("Session saved") }
            }
        }
        .navigationTitle(target.name)
        .environment(\.timeZone, zone)
        .task(id: Key(day: day, observer: observer)) {
            guard let day else { return }
            loading = true; failed = false; report = nil
            do {
                let satellite = target.kind == .satellite ? await model.satellites.catalog()?.orbits.first(where: { String($0.id) == target.bodyID }) : nil
                let smallBody = target.kind == .smallBody ? await model.smallBodies.catalog().first(where: { $0.id == target.bodyID }) : nil
                let result = try await model.planner.report(target: target, observer: observer, day: day, satellite: satellite, smallBody: smallBody)
                try Task.checkCancellation(); report = result; loading = false
            } catch is CancellationError {} catch { failed = true; loading = false }
        }
    }
    private func windows(_ title: LocalizedStringKey, _ intervals: [DateInterval]) -> some View {
        Section {
            Text(title).font(.headline)
            if intervals.isEmpty { Text("No interval") }
            ForEach(intervals, id: \.start) { interval in
                Text("\(ObserverDateFormat.string(interval.start,zone:zone,dateStyle:.none)) – \(ObserverDateFormat.string(interval.end,zone:zone,dateStyle:.none))")
            }
        }
    }
}

struct ObservationTargetActions: View {
    let model: SkyMapViewModel
    let target: ObservationTarget
    var body: some View {
        Section {
            Button {
                model.library.toggleFavorite(target)
            } label: {
                Label(model.library.isFavorite(target) ? "Remove favorite" : "Add to favorites", systemImage: model.library.isFavorite(target) ? "star.fill" : "star")
            }
            Button("Track object") { Task { await model.trackTarget(target) } }
            NavigationLink("Plan observation") { ObservationPlannerView(model: model, target: target) }
        }.onAppear { model.library.record(target) }
    }
}
