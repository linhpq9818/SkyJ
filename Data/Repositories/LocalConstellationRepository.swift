import Foundation

actor LocalConstellationRepository: ConstellationRepositoryProtocol {
    private struct Catalog: Decodable { let schemaVersion: Int; let constellations: [Constellation] }
    private struct ArtworkEntry: Decodable {
        let artwork: ConstellationArtwork?

        init(from decoder: Decoder) throws {
            // A malformed replacement must not invalidate the other illustrations.
            artwork = try? ConstellationArtwork(from: decoder)
        }
    }

    private let url: URL?
    private var cache: [Constellation]?

    init(url: URL?) { self.url = url }

    func constellations() async throws -> [Constellation] {
        if let cache { return cache }
        guard let url else { throw StarCatalogError.missing }
        let data = try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: url))
        guard data.schemaVersion == 1, data.constellations.count == 88,
              Set(data.constellations.map(\.id)).count == 88 else { throw StarCatalogError.invalid }
        let boundaryURL = url.deletingLastPathComponent().appendingPathComponent("boundaries.json")
        let edges = (try? JSONDecoder().decode([String: [ConstellationBoundary]].self, from: Data(contentsOf: boundaryURL))) ?? [:]
        let artworkURL = url.deletingLastPathComponent().appendingPathComponent("artwork.json")
        let artwork = (try? JSONDecoder().decode([String: ArtworkEntry].self, from: Data(contentsOf: artworkURL))) ?? [:]
        let definitions = data.constellations.map { definition in
            var result = definition
            result.boundaryEdgesB1875 = edges[definition.id]
            result.artwork = artwork[definition.id]?.artwork ?? definition.artwork
            return result
        }
        cache = definitions
        return definitions
    }
}
