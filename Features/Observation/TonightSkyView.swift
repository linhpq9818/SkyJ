import SwiftUI
import AstronomyEngine

struct TonightSkyView: View {
    let model: SkyMapViewModel
    let onFind: (ObservationTarget?, Date) -> Void
    @State private var targets: [(ObservationTarget, Double)] = []
    @State private var currentPlanets: [(ObservationTarget, Double)] = []
    @State private var recommendationDate: Date?
    @State private var darknessAvailable = true
    @State private var darkness: [DateInterval] = []
    @State private var events: [AstronomyEvent] = []
    @State private var moon: SolarSystemPosition?
    @State private var loading = false
    @State private var failed = false
    var body: some View {
        List {
            Text("Astronomical visibility depends on the horizon and sky brightness. Weather is unknown.").font(.caption)
            Text(model.time.date, format: .dateTime.month().day().hour().minute())
            if loading { ProgressView() }
            if failed { Text("Event calculations unavailable") }
            if let moon {
                Section("Moon") {
                    LabeledContent("Moon phase", value: phase(moon.lunarPhase))
                    LabeledContent("Illuminated fraction", value: moon.illuminatedFraction.formatted(.percent))
                    LabeledContent("Altitude", value: moon.horizontal.altitudeDegrees.formatted(.number.precision(.fractionLength(1))) + "°")
                }
            }
            if let recommendationDate {
                LabeledContent("Recommendation time", value: ObserverDateFormat.string(recommendationDate,zone:model.timeZone))
                if !darknessAvailable { Text("Astronomical darkness is unavailable in this interval").foregroundStyle(.secondary) }
            }
            ForEach([ObservationTarget.Kind.solarSystem, .star, .constellation, .deepSky], id: \.self) { kind in
                Section(title(kind)) {
                    let available = (kind == .solarSystem ? currentPlanets : targets.filter { $0.0.kind == kind }).prefix(15)
                    if available.isEmpty { Text("No recommended objects above horizon") }
                    ForEach(Array(available.enumerated()), id: \.offset) { _, item in
                        NavigationLink {
                            Form {
                                Button("Find in Sky") { onFind(item.0, kind == .solarSystem ? model.time.date : recommendationDate ?? model.time.date) }
                                ObservationTargetActions(model: model, target: item.0)
                            }.navigationTitle(item.0.name)
                        } label: { LabeledContent(item.0.name, value: item.1.formatted(.number.precision(.fractionLength(1))) + "°") }
                    }
                }
            }
            Section("Astronomical darkness") {
                if darkness.isEmpty && !loading { Text("No interval") }
                ForEach(darkness,id:\.start) { interval in
                    Text("\(ObserverDateFormat.string(interval.start,zone:model.timeZone)) – \(ObserverDateFormat.string(interval.end,zone:model.timeZone))")
                }
            }
            Section("Upcoming events") {
                ForEach(events) { event in
                    NavigationLink {
                        AstronomyEventDetailView(model: model, event: event, onFind: onFind)
                    } label: { LabeledContent(event.title, value: ObserverDateFormat.string(event.date,zone:model.timeZone,dateStyle:.none)) }
                }
            }
        }.navigationTitle("Tonight’s sky")
            .environment(\.timeZone, model.timeZone)
            .task(id: model.observer) { await refresh() }
            .refreshable { await refresh() }
    }
    private func title(_ kind: ObservationTarget.Kind) -> LocalizedStringKey {
        switch kind {
        case .star: "Visible stars"
        case .solarSystem: "Visible planets"
        case .constellation: "Visible constellations"
        case .deepSky: "Deep sky objects"
        case .meteor: "Meteor showers"
        case .satellite: "Satellites"
        case .smallBody: "Comets and asteroids"
        }
    }
    private func phase(_ phase: LunarPhase?) -> String {
        switch phase {
        case .newMoon: String(localized:"New Moon")
        case .waxingCrescent: String(localized:"Waxing Crescent")
        case .firstQuarter: String(localized:"First Quarter")
        case .waxingGibbous: String(localized:"Waxing Gibbous")
        case .fullMoon: String(localized:"Full Moon")
        case .waningGibbous: String(localized:"Waning Gibbous")
        case .lastQuarter: String(localized:"Last Quarter")
        case .waningCrescent: String(localized:"Waning Crescent")
        case nil: String(localized:"Unavailable")
        }
    }
    private func refresh() async {
        moon = model.renderInput.solarSystem?.objects.first(where: { $0.body == .moon })?.position
        loading = true; failed = false
        do {
            let start = model.time.date
            let interval = DateInterval(start: start, duration: 86400)
            let candidates = model.observationCandidates()
            let site = model.observer
            currentPlanets = try await model.planner.rank(targets:candidates.filter { $0.kind == .solarSystem },observer:site,date:start)
            let result = try await model.calendarEvents(interval: interval, includeDaily: true)
            try Task.checkCancellation()
            let solarAltitude = model.renderInput.solarAltitude
            let dusk = result.first { $0.key == "astronomical.dusk" }?.date
            var darkStart: Date? = solarAltitude < -18 ? start : nil
            var intervals: [DateInterval] = []
            for event in result where event.key == "astronomical.dusk" || event.key == "astronomical.dawn" {
                if event.key == "astronomical.dusk" { darkStart = event.date }
                else if let begin = darkStart, event.date > begin { intervals.append(DateInterval(start:begin,end:event.date)); darkStart = nil }
            }
            if let begin = darkStart, interval.end > begin { intervals.append(DateInterval(start:begin,end:interval.end)) }
            darkness = intervals
            darknessAvailable = !intervals.isEmpty
            let recommended = solarAltitude < -18 ? start : dusk?.addingTimeInterval(1800) ?? result.first(where: { $0.key == "sun.set" })?.date ?? start
            let ranked = try await model.planner.rank(targets:candidates,observer:site,date:recommended)
            try Task.checkCancellation(); events = result; targets = ranked; recommendationDate = recommended; loading = false
        } catch is CancellationError {} catch { failed = true; loading = false }
    }
}
