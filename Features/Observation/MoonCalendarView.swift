import SwiftUI
import AstronomyEngine

struct MoonCalendarView: View {
    let model: SkyMapViewModel
    let onFind: (ObservationTarget?, Date) -> Void
    @State private var date: Date
    @State private var days: [SolarSystemPosition] = []
    @State private var transitions: [AstronomyEvent] = []
    @State private var apsides: [LunarApsis] = []
    @State private var failed = false
    @State private var loading = false
    @State private var selected: SolarSystemPosition?
    init(model: SkyMapViewModel, onFind: @escaping (ObservationTarget?, Date) -> Void) {
        self.model = model; self.onFind = onFind; _date = State(initialValue: model.time.date)
    }
    private var interval: DateInterval? {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = model.timeZone
        return calendar.dateInterval(of: .month, for: date)
    }
    private struct Key: Equatable { let interval: DateInterval?; let observer: ObserverPreference }
    var body: some View {
        List {
            DatePicker("Month", selection: $date, in: ObservationTimeController.limits, displayedComponents: .date)
            if loading { ProgressView() }
            if failed { Text("Lunar ephemeris unavailable") }
            Section("Daily lunar phases") {
                ForEach(days, id: \.date) { moon in
                    Button { selected = moon } label: {
                        HStack {
                            Text(moon.date, format: .dateTime.month().day())
                            Spacer()
                            Text(phase(moon))
                            Text(moon.illuminatedFraction, format: .percent.precision(.fractionLength(0)))
                        }.font(.subheadline)
                    }
                }
            }
            Section("Lunar distance extrema") {
                ForEach(apsides) { apsis in
                    Button { selected = apsis.position } label: {
                        VStack(alignment: .leading) {
                            Text(apsis.apogee ? "Apogee" : "Perigee").font(.headline)
                            LabeledContent(ObserverDateFormat.string(apsis.position.date,zone:model.timeZone,timeStyle:.none), value: apsis.position.earthDistanceKilometers.formatted(.number.precision(.fractionLength(0))) + " km")
                        }
                    }
                }
            }
            Section("Phase transitions") {
                ForEach(transitions) { event in NavigationLink {
                    AstronomyEventDetailView(model: model, event: event, onFind: onFind)
                } label: { LabeledContent(event.title, value: ObserverDateFormat.string(event.date,zone:model.timeZone)) } }
            }
        }
        .navigationTitle("Moon calendar")
        .environment(\.timeZone, model.timeZone)
        .sheet(isPresented: Binding(get: { selected != nil }, set: { if !$0 { selected = nil } })) {
            if let moon = selected {
                NavigationStack {
                    Form {
                        LabeledContent("Moon phase", value: phase(moon))
                        LabeledContent("Illuminated fraction", value: moon.illuminatedFraction.formatted(.percent))
                        LabeledContent("Distance from Earth", value: moon.earthDistanceKilometers.formatted(.number.precision(.fractionLength(0))) + " km")
                        LabeledContent("Angular diameter", value: (moon.angularDiameterDegrees * 60).formatted(.number.precision(.fractionLength(2))) + "′")
                        if let elongation = moon.lunarElongationDegrees {
                            LabeledContent("Approximate lunar age", value: (elongation / 360 * 29.53059).formatted(.number.precision(.fractionLength(1))) + " d")
                        }
                        MoonDayEvents(model: model, date: moon.date)
                        NavigationLink("Moon visibility") { ObservationPlannerView(model: model, target: .init(body: .moon), initialDate: moon.date) }
                        Button("Find in Sky") { selected = nil; onFind(.init(body: .moon), moon.date) }
                    }.navigationTitle(ObserverDateFormat.string(moon.date,zone:model.timeZone,timeStyle:.none)).toolbar { Button("Close") { selected = nil } }
                }
            }
        }
        .task(id: Key(interval: interval, observer: model.observer)) {
            guard let interval else { return }
            loading = true; failed = false
            do {
                let values = try await model.planner.moonDays(observer: model.observer, interval: interval, zone: model.timeZone)
                let events = try await model.planner.calendar(observer: model.observer, interval: interval, includeDaily: false)
                let extrema = try await model.planner.lunarApsides(observer: model.observer, interval: interval)
                try Task.checkCancellation(); days = values; apsides = extrema; transitions = events.filter { $0.category == .lunar || ($0.category == .eclipse && $0.target?.body == .moon) }; loading = false
            } catch is CancellationError {} catch { failed = true; loading = false }
        }
    }
    private func phase(_ moon: SolarSystemPosition) -> String {
        switch moon.lunarPhase {
        case .newMoon: String(localized: "New Moon")
        case .waxingCrescent: String(localized: "Waxing Crescent")
        case .firstQuarter: String(localized: "First Quarter")
        case .waxingGibbous: String(localized: "Waxing Gibbous")
        case .fullMoon: String(localized: "Full Moon")
        case .waningGibbous: String(localized: "Waning Gibbous")
        case .lastQuarter: String(localized: "Last Quarter")
        case .waningCrescent: String(localized: "Waning Crescent")
        case nil: String(localized: "Unavailable")
        }
    }
}

private struct MoonDayEvents: View {
    let model: SkyMapViewModel
    let date: Date
    @State private var riseSet: [AstronomyEvent] = []
    @State private var age: Double?
    @State private var loading = true
    @State private var failed = false
    var body: some View {
        Section("Moonrise and moonset") {
            if loading { ProgressView() }
            else if failed { Text("Unavailable") }
            else if riseSet.isEmpty { Text("No event") }
            ForEach(riseSet) { event in LabeledContent(event.title, value: ObserverDateFormat.string(event.date,zone:model.timeZone,dateStyle:.none)) }
            if let age { LabeledContent("Lunar age since new moon", value: age.formatted(.number.precision(.fractionLength(2))) + " d") }
        }.task(id: date) {
            var calendar = Calendar(identifier: .gregorian); calendar.timeZone = model.timeZone
            guard let interval = calendar.dateInterval(of: .day, for: date) else { loading = false; return }
            let events = try? await model.planner.calendar(observer: model.observer, interval: interval, includeDaily: true)
            failed = events == nil
            riseSet = (events ?? []).filter { $0.key == "moon.rise" || $0.key == "moon.set" }
            let prior = DateInterval(start: date.addingTimeInterval(-35*86400), end: date)
            let phases = try? await model.planner.calendar(observer: model.observer, interval: prior, includeDaily: false)
            if let newMoon = phases?.last(where: { $0.key == "new" }) { age = date.timeIntervalSince(newMoon.date)/86400 }
            loading = false
        }
    }
}
