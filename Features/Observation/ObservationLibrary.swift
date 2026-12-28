import Foundation
import Observation

@MainActor @Observable
final class ObservationLibrary {
    private struct Stored: Codable {
        var favorites: [ObservationTarget] = []
        var sessions: [ObservationSession] = []
        var recent: [ObservationTarget] = []
        var searches: [String] = []
        var locations: [ObserverPreference] = []
        var profiles: [TelescopeProfile] = []
        var events: [AstronomyEvent] = []
    }
    private let repository: (any ObservationLibraryRepositoryProtocol)?
    private var stored: Stored
    private(set) var failed = false
    init(repository: (any ObservationLibraryRepositoryProtocol)? = nil) {
        self.repository = repository
        if let data = repository?.load() {
            if let decoded = try? JSONDecoder().decode(Stored.self, from: data) { stored = decoded }
            else { stored = Stored(); failed = true }
        } else { stored = Stored() }
    }
    var favorites: [ObservationTarget] { stored.favorites }
    var sessions: [ObservationSession] { stored.sessions.sorted { $0.date < $1.date } }
    var recent: [ObservationTarget] { stored.recent }
    var searches: [String] { stored.searches }
    var locations: [ObserverPreference] { stored.locations }
    var profiles: [TelescopeProfile] { stored.profiles }
    var events: [AstronomyEvent] { stored.events.sorted { $0.date < $1.date } }
    private func save() {
        do {
            let data = try JSONEncoder().encode(stored)
            repository?.save(data)
            failed = false
        } catch { failed = true }
    }
    func isFavorite(_ target: ObservationTarget) -> Bool { favorites.contains { $0.id == target.id } }
    func toggleFavorite(_ target: ObservationTarget) {
        if isFavorite(target) { stored.favorites.removeAll { $0.id == target.id } }
        else { stored.favorites.append(target) }
        save()
    }
    func record(_ target: ObservationTarget) {
        stored.recent.removeAll { $0.id == target.id }
        stored.recent.insert(target, at: 0)
        stored.recent = Array(stored.recent.prefix(50)); save()
    }
    func recordSearch(_ query: String) {
        let value = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        stored.searches.removeAll { $0.caseInsensitiveCompare(value) == .orderedSame }
        stored.searches.insert(value, at: 0); stored.searches = Array(stored.searches.prefix(20)); save()
    }
    func saveSession(_ session: ObservationSession) {
        stored.sessions.removeAll { $0.id == session.id }; stored.sessions.append(session); save()
    }
    func deleteSession(_ id: UUID) { stored.sessions.removeAll { $0.id == id }; save() }
    func saveLocation(_ location: ObserverPreference) {
        stored.locations.removeAll { $0.location == location.location }
        stored.locations.append(location); save()
    }
    func deleteLocation(_ location: ObserverPreference) { stored.locations.removeAll { $0 == location }; save() }
    func saveProfile(_ profile: TelescopeProfile) {
        guard profile.valid else { return }
        stored.profiles.removeAll { $0.id == profile.id }; stored.profiles.append(profile); save()
    }
    func deleteProfile(_ id: UUID) { stored.profiles.removeAll { $0.id == id }; save() }
    func toggleEvent(_ event: AstronomyEvent) {
        if stored.events.contains(where: { $0.id == event.id }) { stored.events.removeAll { $0.id == event.id } }
        else { stored.events.append(event) }
        save()
    }
}
