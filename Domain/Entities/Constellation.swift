import Foundation
import simd

typealias ConstellationID = String

struct ConstellationSegment: Codable, Equatable, Sendable {
    let first: String
    let second: String
}

struct ConstellationArtwork: Codable, Equatable, Sendable {
    enum BlendMode: String, Codable, Sendable {
        case luminance, alpha, additive
    }

    enum AlphaMode: String, Codable, Sendable {
        case straight, premultiplied
    }

    struct Anchor: Codable, Equatable, Sendable {
        let starID: String
        let u: Double
        let v: Double
    }
    let texture: String
    let anchors: [Anchor]
    var scale: Double? = nil
    var rotationDegrees: Double? = nil
    var opacity: Double? = nil
    var blendMode: BlendMode? = nil
    var luminanceReveal: Bool? = nil
    // Optional sRGB ASTC (4×4, 6×6, or 8×8) KTX with offline mips. Premultiply in linear light.
    // ImageIO handles the raster fallback's alpha independently.
    var astcTexture: String? = nil
    var alphaMode: AlphaMode? = nil
    /// True when offline remastering already applied Celestial Spirits grading.
    /// The shader keeps edge awakening animation while skipping duplicate tint/contrast.
    var preGraded: Bool? = nil

    var effectiveBlend: BlendMode { blendMode ?? .luminance }
    var opacityMultiplier: Float { Float(min(1, max(0, opacity ?? 1))) }
    var textureKey: String {
        guard let astcTexture else { return texture }
        return "\(texture)|\(astcTexture)|\(alphaMode?.rawValue ?? "straight")"
    }
    var imageKey: String { effectiveBlend == .luminance ? texture : texture + "|rgba" }

    /// The Modern art collection depicts the former Argo Navis and the serpent
    /// bearer as combined illustrations using the source's published anchors.
    static func ownerID(for id: ConstellationID?) -> ConstellationID? {
        switch id {
        case "Pup","Vel": "Car"
        case "Ser": "Oph"
        default: id
        }
    }

    var resourceURL: URL? { Self.url(for: texture) }
    var astcURL: URL? { astcTexture.flatMap { Self.url(for: $0) } }

    private static func url(for name: String) -> URL? {
        let path = name as NSString
        let directory = path.deletingLastPathComponent
        return Bundle.main.url(forResource: path.lastPathComponent, withExtension: nil, subdirectory: directory.isEmpty ? nil : directory)
    }
}

struct ConstellationBoundary: Codable, Equatable, Sendable {
    struct Point: Codable, Equatable, Sendable {
        let raDegrees: Double
        let decDegrees: Double
    }
    let points: [Point]
}

struct Constellation: Codable, Identifiable, Equatable, Sendable {
    let id: ConstellationID
    let latinName: String
    let englishName: String
    let vietnameseName: String
    let segments: [ConstellationSegment]
    let fallbackSegments: [ConstellationSegment]
    var artwork: ConstellationArtwork? = nil
    var boundary: ConstellationBoundary? = nil
    var boundaries: [ConstellationBoundary]? = nil
    var boundaryEdgesB1875: [ConstellationBoundary]? = nil

    var localizedName: String { Locale.current.language.languageCode?.identifier == "vi" ? vietnameseName : latinName }
    func matches(_ query: String) -> Bool {
        [id, latinName, englishName, vietnameseName].contains { $0.localizedStandardContains(query) }
    }
}
