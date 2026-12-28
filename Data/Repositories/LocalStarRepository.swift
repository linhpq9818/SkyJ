import Foundation

enum StarCatalogError: Error { case missing, invalid }
struct StarCatalogLoader {
    private struct File: Decodable { let stars: [Star]; let epoch: Double; let schemaVersion: Int }
    static func load(url: URL?) throws -> [Star] {
        guard let url else { throw StarCatalogError.missing }
        let file = try JSONDecoder().decode(File.self, from: Data(contentsOf: url))
        guard file.schemaVersion == 1, file.epoch == 2000, !file.stars.isEmpty,
              Set(file.stars.map(\.id)).count == file.stars.count,
              file.stars.allSatisfy({ $0.coordinates != nil && (0..<360).contains($0.raDegrees) && $0.magnitude.isFinite && $0.name != "Sol" && $0.name != "Sun" }) else { throw StarCatalogError.invalid }
        return file.stars.sorted { $0.magnitude < $1.magnitude }
    }
}
actor LocalStarRepository: StarRepositoryProtocol {
    private let url: URL?
    private var cache: [Star]?
    private var database: SQLiteStarCatalog? {
        guard let url, url.pathExtension == "sqlite" else { return nil }
        return SQLiteStarCatalog(url: url)
    }
    init(url: URL?) { self.url = url }
    func stars() async throws -> [Star] {
        if let database { return try database.stars() }
        if let cache { return cache }
        let stars = try StarCatalogLoader.load(url: url)
        cache = stars
        return stars
    }
    func renderRecords() async throws -> [StarRenderRecord] {
        if let database { return try database.renderRecords() }
        return try await stars().compactMap(StarRenderRecord.init(star:))
    }
    func star(id: String) async throws -> Star? {
        if let database { return try database.stars(id: id).first }
        return try await stars().first { $0.id == id }
    }
    func search(_ query: String) async throws -> [Star] {
        if let database {
            let key = query.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX")).filter { !$0.isWhitespace }
            return try database.stars(query: key)
        }
        let stars = try await stars()
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return term.isEmpty ? Array(stars.prefix(20)) : stars.filter {
            $0.matches(term)
        }
    }
}
struct MockStarRepository: StarRepositoryProtocol {
    let values: [Star]
    func stars() async throws -> [Star] { values }
    func search(_ query: String) async throws -> [Star] { values.filter { query.isEmpty || $0.matches(query) } }
}

extension Star {
    func matches(_ term: String) -> Bool {
        displayName.localizedStandardContains(term) || id.localizedStandardContains(term)
            || hip.map { "HIP \($0)".localizedStandardContains(term) } == true
            || hd.map { "HD \($0)".localizedStandardContains(term) } == true
            || hr.map { "HR \($0)".localizedStandardContains(term) } == true
            || bayer?.localizedStandardContains(term) == true
            || flamsteed?.localizedStandardContains(term) == true
            || bayerFlamsteed?.localizedStandardContains(term) == true
    }
}
