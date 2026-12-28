import Foundation
import AstronomyEngine

/// CelesTrak GP/OMM JSON, queried at most once every two hours. Cached data remains available offline.
actor SatelliteRepository: SatelliteRepositoryProtocol {
    private let file: URL?
    private let seed: URL?
    private var cached: SatelliteCatalog?
    private var lastAttempts: [String: Date] = [:]
    private var downloading = false

    init(file: URL?, seed: URL? = nil) { self.file = file; self.seed = seed }
    func catalog() -> SatelliteCatalog? {
        if let cached { return cached }
        for url in [file,seed].compactMap({ $0 }) {
            if let data = try? Data(contentsOf:url), let catalog = try? JSONDecoder().decode(SatelliteCatalog.self,from:data),
               !catalog.orbits.isEmpty, Set(catalog.orbits.map(\.id)).count == catalog.orbits.count, catalog.orbits.allSatisfy(\.valid) {
                cached = catalog; return catalog
            }
        }
        return nil
    }
    func refresh(group: String, progress: (@Sendable (Double?) -> Void)?) async throws -> SatelliteCatalog {
        guard ["stations","visual"].contains(group), !downloading else { throw URLError(.resourceUnavailable) }
        if let previous = catalog(), let updated = previous.groupUpdated?[group], Date().timeIntervalSince(updated) < 7200 { return previous }
        if let lastAttempt = lastAttempts[group], Date().timeIntervalSince(lastAttempt) < 7200 { throw URLError(.resourceUnavailable) }
        guard let endpoint = URL(string: "https://celestrak.org/NORAD/elements/gp.php?GROUP=\(group)&FORMAT=json") else { throw URLError(.badURL) }
        lastAttempts[group] = Date()
        downloading = true
        defer { downloading = false }
        let data = try await ScientificDownload.data(from: endpoint,limit:2_000_000,progress:progress)
        return try importCatalog(data, group: group)
    }
    func importCatalog(_ data: Data, group: String = "import") throws -> SatelliteCatalog {
        guard data.count < 2_000_000 else { throw SatelliteError.invalidCatalog }
        let rows = try JSONDecoder().decode([OMM].self, from: data)
        let orbits = try rows.map { try $0.orbit() }
        guard !orbits.isEmpty, Set(orbits.map(\.id)).count == orbits.count, orbits.allSatisfy(\.valid) else { throw SatelliteError.invalidCatalog }
        try Task.checkCancellation()
        let previous = catalog()
        var merged = Dictionary(uniqueKeysWithValues: (previous?.orbits ?? []).map { ($0.id,$0) })
        for orbit in orbits where merged[orbit.id].map({ $0.epoch <= orbit.epoch }) ?? true { merged[orbit.id] = orbit }
        var updates = previous?.groupUpdated ?? [:]
        updates[group] = Date()
        let next = SatelliteCatalog(downloaded: Date(), orbits: merged.values.sorted { $0.name < $1.name }, groupUpdated: updates)
        if let file {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(next).write(to: file, options: .atomic)
        }
        cached = next
        return next
    }
    func trajectory(orbit: SatelliteOrbit, observer: ObserverPreference, from start: Date) throws -> [SatellitePosition] {
        var values: [SatellitePosition] = []
        for seconds in stride(from: 0, through: 5400, by: 60) {
            try Task.checkCancellation()
            if let position = try? orbit.position(at: start.addingTimeInterval(Double(seconds)), observer: observer.location, heightMeters: observer.altitudeMeters ?? 0) {
                values.append(position)
            } else { break }
        }
        return values
    }
    func passes(orbit: SatelliteOrbit, observer: ObserverPreference, interval: DateInterval) throws -> [SatellitePass] {
        try orbit.passes(observer: observer.location, heightMeters: observer.altitudeMeters ?? 0, interval: interval)
    }

    private struct OMM: Decodable {
        let OBJECT_NAME: String
        let NORAD_CAT_ID: Int
        let EPOCH: String
        let MEAN_MOTION, ECCENTRICITY, INCLINATION, RA_OF_ASC_NODE, ARG_OF_PERICENTER, MEAN_ANOMALY, BSTAR, MEAN_MOTION_DOT, MEAN_MOTION_DDOT: Double
        func orbit() throws -> SatelliteOrbit {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            let timestamp = EPOCH.hasSuffix("Z") ? EPOCH : EPOCH + "Z"
            let epoch = formatter.date(from: EPOCH) ?? formatter.date(from: timestamp) ?? ISO8601DateFormatter().date(from: EPOCH) ?? ISO8601DateFormatter().date(from: timestamp)
            guard let epoch else { throw SatelliteError.invalidCatalog }
            return SatelliteOrbit(id: NORAD_CAT_ID, name: OBJECT_NAME, epoch: epoch, meanMotion: MEAN_MOTION, eccentricity: ECCENTRICITY,
                inclination: INCLINATION, raan: RA_OF_ASC_NODE, argumentOfPerigee: ARG_OF_PERICENTER, meanAnomaly: MEAN_ANOMALY,
                bstar: BSTAR, ndot: MEAN_MOTION_DOT, nddot: MEAN_MOTION_DDOT)
        }
    }
}
