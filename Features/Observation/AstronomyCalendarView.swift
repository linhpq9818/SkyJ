import SwiftUI
import AstronomyEngine

struct AstronomyCalendarView: View {
    let model: SkyMapViewModel
    let onFind: (ObservationTarget?, Date) -> Void
    @State private var date: Date
    @State private var scope = Scope.week
    @State private var category: AstronomyEvent.Category?
    @State private var localOnly = false
    @State private var events: [AstronomyEvent] = []
    @State private var loading = false
    @State private var failed = false
    enum Scope: String, CaseIterable, Identifiable {
        case day, week, month, upcoming
        var id: Self { self }
        var name: LocalizedStringKey {
            switch self { case .day: "Day"; case .week: "Week"; case .month: "Month"; case .upcoming: "Upcoming" }
        }
    }
    init(model: SkyMapViewModel, onFind: @escaping (ObservationTarget?, Date) -> Void) {
        self.model = model; self.onFind = onFind; _date = State(initialValue: model.time.date)
    }
    private var interval: DateInterval? {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = model.timeZone
        switch scope {
        case .day: return calendar.dateInterval(of: .day, for: date)
        case .week: return calendar.dateInterval(of: .weekOfYear, for: date)
        case .month: return calendar.dateInterval(of: .month, for: date)
        case .upcoming:
            guard let end = calendar.date(byAdding: .day, value: 30, to: date) else { return nil }
            return DateInterval(start: date, end: end)
        }
    }
    private struct Key: Equatable { let interval: DateInterval?; let observer: ObserverPreference }
    var body: some View {
        List {
            DatePicker("Date", selection: $date, in: ObservationTimeController.limits, displayedComponents: .date)
            Picker("Range", selection: $scope) { ForEach(Scope.allCases) { Text($0.name).tag($0) } }.pickerStyle(.segmented)
            Picker("Category", selection: $category) {
                Text("All categories").tag(nil as AstronomyEvent.Category?)
                ForEach(AstronomyEvent.Category.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
            }
            Toggle("Locally visible", isOn: $localOnly)
            if loading { ProgressView() }
            if failed { Text("Events unavailable") }
            let filtered = events.filter { (category == nil || $0.category == category) && (!localOnly || $0.visible == true) }
            if filtered.isEmpty && !loading && !failed { Text("No events in this range") }
            ForEach(filtered) { event in
                NavigationLink {
                    AstronomyEventDetailView(model: model, event: event, onFind: onFind)
                } label: {
                    VStack(alignment: .leading) {
                        Text(event.title)
                        Text(event.date, format: .dateTime.month().day().hour().minute()).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle("Astronomy calendar")
        .environment(\.timeZone, model.timeZone)
        .task(id: Key(interval: interval, observer: model.observer)) {
            guard let interval else { return }
            loading = true; failed = false; events = []
            do {
                let values = try await model.calendarEvents(interval: interval, includeDaily: true)
                try Task.checkCancellation(); events = values; loading = false
            } catch is CancellationError {} catch { failed = true; loading = false }
        }
    }
}

struct AstronomyEventDetailView: View {
    let model: SkyMapViewModel
    let event: AstronomyEvent
    let onFind: (ObservationTarget?, Date) -> Void
    @AppStorage("reminderLeadMinutes") private var lead = 30
    var body: some View {
        Form {
            LabeledContent("Date", value: ObserverDateFormat.string(event.date,zone:model.timeZone))
            LabeledContent("Category", value: event.category.title)
            Text(event.local ? "Location-dependent event" : "Global astronomical event")
            if let visible = event.visible {
                if event.category == .eclipse { Text(visible ? "Moon above horizon at greatest eclipse" : "Moon below horizon at greatest eclipse") }
                else { Text(visible ? "Geometrically observable" : "Not observable at this location") }
            }
            if event.category == .eclipse {
                Text("NASA catalog time of greatest eclipse. Local contact times and solar eclipse visibility are unavailable.").font(.caption)
            } else {
                Text("Approximate event time from the astronomical ephemeris.").font(.caption)
                if event.key.hasSuffix(".rise") || event.key.hasSuffix(".set") { Text("Standard horizon refraction and apparent upper limb are assumed.").font(.caption) }
            }
            Button("Jump to event time") { onFind(nil, event.date) }
            if let target = event.target { Button("Find in Sky") { onFind(target, event.date) } }
            Button(model.library.events.contains(where: { $0.id == event.id }) ? "Remove favorite" : "Add to favorites") { model.library.toggleEvent(event) }
            ReminderLeadPicker(lead:$lead)
            Button("Schedule reminder") {
                Task { await model.reminders.schedule(id: event.id, title: event.title, date: event.date, leadMinutes: lead, target: event.target, event: event) }
            }
            Button("Cancel reminder") { model.reminders.cancel(id: event.id) }
            if let message = model.reminders.message { Text(message).font(.caption) }
        }.navigationTitle(event.title).environment(\.timeZone, model.timeZone)
    }
}


struct ReminderLeadPicker: View {
    @Binding var lead: Int
    var body: some View {
        Picker("Reminder lead time", selection:$lead) {
            Text("At event time").tag(0)
            Text("5 minutes").tag(5)
            Text("15 minutes").tag(15)
            Text("30 minutes").tag(30)
            Text("1 hour").tag(60)
        }
    }
}
