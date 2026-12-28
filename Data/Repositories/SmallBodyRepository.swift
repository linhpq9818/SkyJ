import Foundation
import AstronomyEngine

/// JPL SBDB osculating elements. Cache updates are validated and atomically persisted.
actor SmallBodyRepository: SmallBodyRepositoryProtocol {
    private let file: URL?
    private let seed: URL?
    private var cache: [SmallBodyOrbit]?
    private var downloading = false
    init(file: URL?, seed: URL? = nil) { self.file = file; self.seed = seed }
    func catalog() -> [SmallBodyOrbit] {
        if let cache { return cache }
        var entries: [String: SmallBodyOrbit] = [:]
        for url in [seed, file].compactMap({ $0 }) {
            if let data = try? Data(contentsOf: url), let orbits = try? JSONDecoder().decode([SmallBodyOrbit].self, from: data), orbits.allSatisfy(\.valid) {
                for orbit in orbits { entries[orbit.id] = orbit }
            }
        }
        let orbits = entries.values.sorted { $0.name < $1.name }
        cache = orbits; return orbits
    }
    func download(designation: String, date: Date, progress: (@Sendable (Double?) -> Void)?) async throws -> SmallBodyOrbit {
        guard !downloading else { throw URLError(.resourceUnavailable) }
        downloading = true
        defer { downloading = false }
        var components = URLComponents()
        components.scheme = "https"; components.host = "ssd-api.jpl.nasa.gov"; components.path = "/sbdb.api"
        let query = designation.hasPrefix("spk:") ? URLQueryItem(name:"spk",value:String(designation.dropFirst(4))) : URLQueryItem(name:"sstr",value:designation)
        components.queryItems = [query, URLQueryItem(name:"full-prec",value:"true")]
        guard let url = components.url else { throw URLError(.badURL) }
        let data = try await ScientificDownload.data(from:url,limit:1_000_000,progress:{ value in progress?(value.map { $0*0.5 }) })
        let row = try JSONDecoder().decode(Response.self, from: data)
        guard row.signature.version == "1.3", row.orbit.equinox == "J2000",
              let epoch = Double(row.orbit.epoch) else { throw SmallBodyError.invalidOrbit }
        func element(_ name: String) throws -> Double {
            guard let text = row.orbit.elements.first(where: { $0.name == name })?.value, let value = Double(text) else { throw SmallBodyError.unsupportedOrbit }
            return value
        }
        var orbit = try SmallBodyOrbit(id: row.object.spkid, name: row.object.fullname, classification: row.object.orbit_class.name,
            epochTDB: epoch, solution: row.orbit.orbit_id, eccentricity: element("e"), semimajorAxis: element("a"),
            inclination: element("i"), node: element("om"), argument: element("w"), meanAnomaly: element("ma"), meanMotion: element("n"),
            nearEarth: row.object.neo ?? false, comet: row.object.kind.hasPrefix("c"), conditionCode: row.orbit.condition_code, downloaded: Date())
        if let updated = try? await horizons(row: row, date: date, progress: progress) { orbit = updated }
        guard orbit.valid else { throw SmallBodyError.unsupportedOrbit }
        progress?(1)
        try Task.checkCancellation()
        var entries = catalog()
        let jd = try JulianDateCalculator.julianDate(from: date)
        if let previous = entries.first(where: { $0.id == orbit.id }),
           abs(previous.epochTDB-jd) < abs(orbit.epochTDB-jd), abs(previous.epochTDB-jd) <= previous.validityDays {
            return previous
        }
        entries.removeAll { $0.id == orbit.id }; entries.append(orbit)
        if let file {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(entries).write(to: file, options: .atomic)
        }
        cache = entries
        return orbit
    }
    func trajectory(orbit: SmallBodyOrbit, observer: ObserverPreference, from start: Date) throws -> [SmallBodyPosition] {
        var values: [SmallBodyPosition] = []
        for day in 0...7 {
            try Task.checkCancellation()
            let date = start.addingTimeInterval(Double(day)*86400)
            guard let context = try? AstronomyEngine().makeObservationContext(observer: observer.location,date:date),
                  let position = try? orbit.position(context:context,heightMeters:observer.altitudeMeters ?? 0) else { break }
            values.append(position)
        }
        return values
    }
    private func horizons(row: Response, date: Date, progress: (@Sendable (Double?) -> Void)?) async throws -> SmallBodyOrbit {
        let comet = row.object.kind.hasPrefix("c")
        let command = comet ? "DES=\(row.object.des);CAP;NOFRAG" : "DES=\(row.object.spkid);"
        let jd = try JulianDateCalculator.julianDate(from: date)
        var components = URLComponents()
        components.scheme = "https"; components.host = "ssd.jpl.nasa.gov"; components.path = "/api/horizons.api"
        let parameters = ["format":"json", "COMMAND":"'"+command+"'", "MAKE_EPHEM":"'YES'", "EPHEM_TYPE":"'ELEMENTS'", "CENTER":"'500@10'", "TLIST":"'"+String(jd)+"'", "REF_PLANE":"'ECLIPTIC'", "OUT_UNITS":"'AU-D'", "CSV_FORMAT":"'YES'", "OBJ_DATA":"'NO'"]
        components.queryItems = parameters.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let url = components.url else { throw URLError(.badURL) }
        let data = try await ScientificDownload.data(from:url,limit:1_000_000,progress:{ value in progress?(value.map { 0.5+$0*0.5 }) })
        struct Horizons: Decodable { let signature: Response.Signature; let result: String; let error: String? }
        let result = try JSONDecoder().decode(Horizons.self, from: data)
        guard result.signature.version == "1.2", result.error == nil, result.result.contains("Ecliptic of J2000.0"),
              let start = result.result.range(of: "$$SOE"), let end = result.result.range(of: "$$EOE"), start.upperBound < end.lowerBound else { throw SmallBodyError.invalidOrbit }
        let values = result.result[start.upperBound..<end.lowerBound].split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard values.count >= 12, let epoch = Double(values[0]), let e = Double(values[2]), let i = Double(values[4]), let om = Double(values[5]),
              let w = Double(values[6]), let n = Double(values[8]), let m = Double(values[9]), let a = Double(values[11]) else { throw SmallBodyError.invalidOrbit }
        return SmallBodyOrbit(id: row.object.spkid,name: row.object.fullname,classification: row.object.orbit_class.name,epochTDB: epoch,
            solution: "Horizons / " + row.orbit.orbit_id,eccentricity: e,semimajorAxis: a,inclination: i,node: om,argument: w,
            meanAnomaly: m,meanMotion: n,nearEarth: row.object.neo ?? false,comet: comet,conditionCode: row.orbit.condition_code,downloaded: Date())
    }
    private struct Response: Decodable {
        struct Signature: Decodable { let version: String }
        struct Object: Decodable {
            struct Classification: Decodable { let name: String }
            let spkid: String; let des: String; let fullname: String; let kind: String; let neo: Bool?
            let orbit_class: Classification
        }
        struct Orbit: Decodable {
            struct Element: Decodable { let name: String; let value: String }
            let epoch: String; let equinox: String; let orbit_id: String; let condition_code: String?
            let elements: [Element]
        }
        let signature: Signature; let object: Object; let orbit: Orbit
    }
}
