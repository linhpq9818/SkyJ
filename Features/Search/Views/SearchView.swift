import SwiftUI
import AstronomyEngine

struct SearchView: View {
    let model: SkyMapViewModel
    let onFind: (Star) -> Void
    let onConstellation: (Constellation) -> Void
    let onSolarBody: (SolarSystemBody) -> Void
    var onDeepSky: (DeepSkyObject) -> Void = { _ in }
    @Bindable var search: StarSearchViewModel
    var onSatellite: (SatelliteOrbit) -> Void = { _ in }
    @State private var satelliteResults: [SatelliteOrbit] = []
    @State private var smallBodyResults: [SmallBodyOrbit] = []
    var onSmallBody: (SmallBodyOrbit) -> Void = { _ in }
    var onMeteor: (ObservationTarget?, Date) -> Void = { _,_ in }
    var onEvent: (ObservationTarget?, Date) -> Void = { _,_ in }
    @State private var events: [AstronomyEvent] = []
    @State private var category = Category.all
    @State private var eventLoading = false
    @State private var eventFailed = false
    private enum Category: String, CaseIterable, Identifiable, Hashable {
        case all, stars, constellations, solar, deepSky, satellites, smallBodies, meteors, events
        var id: Self { self }
        var title: LocalizedStringKey {
            switch self {
            case .all: "All categories"
            case .stars: "Stars"
            case .constellations: "Constellations"
            case .solar: "Solar system"
            case .deepSky: "Deep sky objects"
            case .satellites: "Satellites"
            case .smallBodies: "Comets and asteroids"
            case .meteors: "Meteor showers"
            case .events: "Upcoming events"
            }
        }
    }
    private func includes(_ value: Category) -> Bool { category == .all || category == value }
    private var eventResults: [AstronomyEvent] { events.filter { search.query.isEmpty ? category == .events : $0.title.localizedStandardContains(search.query) } }
    private var meteorResults: [MeteorShower] { MeteorShower.all.filter { search.query.isEmpty ? category == .meteors : ($0.name.localizedStandardContains(search.query) || $0.id.localizedStandardContains(search.query)) } }
    private var hasResults: Bool {
        (includes(.stars) && !search.results.isEmpty) ||
        (includes(.constellations) && !search.constellationResults.isEmpty) ||
        (includes(.solar) && !search.solarResults.isEmpty) ||
        (includes(.deepSky) && !search.deepSkyResults.isEmpty) ||
        (includes(.satellites) && !satelliteResults.isEmpty) ||
        (includes(.smallBodies) && !smallBodyResults.isEmpty) ||
        (includes(.meteors) && !meteorResults.isEmpty) ||
        (includes(.events) && !eventResults.isEmpty)
    }
    var body: some View {
        List {
            Picker("Category", selection: $category) { ForEach(Category.allCases) { Text($0.title).tag($0) } }
            if search.query.isEmpty, !model.library.searches.isEmpty {
                Section("Recent searches") {
                    ForEach(model.library.searches, id: \.self) { term in Button(term) { search.query = term } }
                }
            }
            if search.loading { ProgressView() }
            if search.failed { Text("Catalog unavailable") }
            if !search.loading && !eventLoading && !hasResults {
                ContentUnavailableView.search(text: search.query)
            }
            if includes(.solar), !search.solarResults.isEmpty {
                Section("Solar system") {
                    ForEach(search.solarResults) { body in
                        Button { model.library.recordSearch(search.query); onSolarBody(body) } label: {
                            Label(body.localizedName,systemImage:body == .sun ? "sun.max" : (body == .moon ? "moon" : "circle.fill"))
                        }
                    }
                }
            }
            if includes(.constellations), !search.constellationResults.isEmpty {
                Section("Constellations") {
                    ForEach(search.constellationResults) { item in
                        Button { model.library.recordSearch(search.query); onConstellation(item) } label: {
                            VStack(alignment: .leading) { Text(item.localizedName).font(.headline); Text("\(item.latinName) · \(item.id)").font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                }
            }
            if includes(.smallBodies), !smallBodyResults.isEmpty {
                Section("Comets and asteroids") {
                    ForEach(smallBodyResults) { orbit in Button { model.library.recordSearch(search.query); onSmallBody(orbit) } label: { Text(orbit.name) } }
                }
            }
            if includes(.meteors), !meteorResults.isEmpty {
                Section("Meteor showers") {
                    ForEach(meteorResults) { shower in
                        if shower.target != nil {
                            NavigationLink(shower.name) {
                                MeteorShowerDetailView(model: model, shower: shower, onFind: { target, date in
                                    onMeteor(target, date)
                                })
                            }
                        }
                    }
                }
            }
            if includes(.satellites), !satelliteResults.isEmpty {
                Section("Satellites") {
                    ForEach(satelliteResults) { orbit in
                        Button { model.library.recordSearch(search.query); onSatellite(orbit) } label: { Text(orbit.name) }
                    }
                }
            }
            if includes(.deepSky), !search.deepSkyResults.isEmpty {
                Section("Deep sky objects") {
                    ForEach(search.deepSkyResults) { object in
                        Button { model.library.recordSearch(search.query); onDeepSky(object) } label: {
                            VStack(alignment: .leading) {
                                Text(object.title)
                                Text(object.typeName).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            if includes(.events) {
                if eventLoading { ProgressView("Calculating events…") }
                if eventFailed { Text("Events unavailable") }
                if !eventResults.isEmpty {
                    Section("Upcoming events") {
                        ForEach(eventResults.prefix(100)) { event in
                            NavigationLink(event.title) {
                                AstronomyEventDetailView(model: model, event: event, onFind: onEvent)
                            }
                        }
                    }
                }
            }
            if includes(.stars) {
            ForEach(search.results) { star in
                Button { model.library.recordSearch(search.query); model.library.record(.init(star: star)); onFind(star) } label: {
                    HStack {
                        VStack(alignment: .leading) {
                            Text(star.displayName).font(.headline)
                            Text("\(star.id) · \(star.constellation)").font(.caption).foregroundStyle(.secondary)
                            if let result = model.observation(for: star) {
                                Text(result.isAboveHorizon ? LocalizedStringKey("Above horizon") : LocalizedStringKey("Below horizon")).font(.caption)
                            }
                        }
                        Spacer()
                        Text(star.magnitude, format: .number.precision(.fractionLength(2)))
                        Label("Find in Sky", systemImage: "location.viewfinder").labelStyle(.iconOnly)
                    }
                }.accessibilityHint("Find in Sky").accessibilityIdentifier("star-\(star.id)")
            }
            }
        }
        .navigationTitle("Explore the sky")
        .searchable(text: $search.query, prompt: "Name or catalog identifier")
        .onSubmit(of: .search) { model.library.recordSearch(search.query) }
        .task(id: model.observer) {
            eventLoading = true; eventFailed = false
            let start = model.time.date
            do {
                let values = try await model.calendarEvents(interval: DateInterval(start: start, duration: 30*86400), includeDaily: true)
                try Task.checkCancellation(); events = values; eventLoading = false
            } catch is CancellationError {} catch { eventLoading = false; eventFailed = true }
        }
        .task(id: search.query) {
            let query = search.query
            let catalog = await model.satellites.catalog()
            let smallBodies = await model.smallBodies.catalog()
            if !Task.isCancelled {
                smallBodyResults = smallBodies.filter { query.isEmpty || ($0.name.localizedStandardContains(query) || $0.id.contains(query)) }
                satelliteResults = (catalog?.orbits ?? []).filter { query.isEmpty || ($0.name.localizedStandardContains(query) || String($0.id).contains(query)) }
            }
            await search.search()
        }
    }
}
