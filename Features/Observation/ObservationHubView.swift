import SwiftUI
import AstronomyEngine

struct ObservationHubView: View {
    let model: SkyMapViewModel
    let onFind: (ObservationTarget?, Date) -> Void
    var body: some View {
        List {
            Section("Explore") {
                NavigationLink("Observation planner") { ObservationTargetPickerView(model: model) }
                NavigationLink("Astronomy calendar") { AstronomyCalendarView(model: model, onFind: onFind) }
                NavigationLink("Comets and asteroids") { SmallBodyView(model: model, onFind: { orbit in onFind(nil, model.time.requestedDate); model.findSmallBody(orbit) }) }
                NavigationLink("Satellites") { SatelliteView(model: model, onFind: { orbit in onFind(nil, model.time.requestedDate); model.findSatellite(orbit) }) }
                NavigationLink("Meteor showers") { MeteorShowerView(model: model, onFind: onFind) }
                NavigationLink("Moon calendar") { MoonCalendarView(model: model, onFind: onFind) }
                NavigationLink("Tonight’s sky") { TonightSkyView(model: model, onFind: onFind) }
                NavigationLink("Telescope and binoculars") { TelescopeProfilesView(model: model) }
            }
            Section("Favorites") {
                if model.library.favorites.isEmpty { Text("No favorites yet") }
                ForEach(model.library.favorites) { target in targetRow(target) }
                ForEach(model.library.events) { event in
                    NavigationLink(event.title) { AstronomyEventDetailView(model: model, event: event, onFind: onFind) }
                }
            }
            Section("Observation sessions") {
                let planned = model.library.sessions.filter { !$0.observed }
                if planned.isEmpty { Text("No saved sessions") }
                sessionRows(planned)
            }
            Section("Observation history") {
                let history = model.library.sessions.filter(\.observed)
                if history.isEmpty { Text("No completed observations") }
                sessionRows(history)
            }
            Section("Recent objects") {
                ForEach(model.library.recent) { target in targetRow(target) }
            }
            Section("Saved observer locations") {
                Button("Save current location") { model.library.saveLocation(model.observer) }
                ForEach(Array(model.library.locations.enumerated()), id: \.offset) { _, location in
                    Button {
                        try? model.useSavedObserver(location)
                    } label: { Text(location.name ?? "\(location.location.latitude), \(location.location.longitude)") }
                }.onDelete { offsets in
                    let values = offsets.map { model.library.locations[$0] }
                    for value in values { model.library.deleteLocation(value) }
                }
            }
            if model.library.failed { Text("User data could not be saved or loaded").foregroundStyle(.orange) }
        }.navigationTitle("Observation tools")
    }
    private func sessionRows(_ sessions: [ObservationSession]) -> some View {
        ForEach(sessions) { session in
            NavigationLink {
                ObservationSessionView(model:model,session:session,onFind:onFind)
            } label: {
                VStack(alignment:.leading) {
                    Text(session.target.name)
                    Text(session.date,format:.dateTime.month().day().hour().minute()).font(.caption)
                }
            }
        }.onDelete { offsets in
            for index in offsets {
                let id = sessions[index].id
                model.library.deleteSession(id); model.reminders.cancel(id:id.uuidString)
            }
        }
    }
    private func targetRow(_ target: ObservationTarget) -> some View {
        NavigationLink(target.name) {
            Form {
                Button("Find in Sky") { onFind(target, model.time.date) }
                ObservationTargetActions(model: model, target: target)
            }.navigationTitle(target.name)
        }
    }
}

private struct ObservationSessionView: View {
    let model: SkyMapViewModel
    @State var session: ObservationSession
    @AppStorage("reminderLeadMinutes") private var lead = 30
    let onFind: (ObservationTarget?, Date) -> Void
    var body: some View {
        Form {
            DatePicker("Date", selection: $session.date, in: ObservationTimeController.limits)
            Text(session.observer.name ?? "\(session.observer.location.latitude), \(session.observer.location.longitude)")
            TextField("Observation notes", text: $session.notes, axis: .vertical)
            Toggle("Observed", isOn: $session.observed)
            Button("Save changes") {
                model.library.saveSession(session)
                let value = session
                Task { await model.reminders.rescheduleIfScheduled(id:value.id.uuidString,title:value.target.name,date:value.date,target:value.target) }
            }
            Button("Find in Sky") {
                try? model.useSavedObserver(session.observer)
                onFind(session.target, session.date)
            }
            ReminderLeadPicker(lead: $lead)
            Button("Schedule reminder") {
                Task { await model.reminders.schedule(id: session.id.uuidString, title: session.target.name, date: session.date, leadMinutes: lead, target: session.target) }
            }
            Button("Cancel reminder") { model.reminders.cancel(id: session.id.uuidString) }
            if let message = model.reminders.message { Text(message) }
        }.navigationTitle(session.target.name).environment(\.timeZone,session.observer.timeZoneIdentifier.flatMap(TimeZone.init(identifier:)) ?? model.timeZone)
    }
}
