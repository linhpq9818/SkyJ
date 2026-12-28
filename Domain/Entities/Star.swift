import Foundation
import AstronomyEngine
import simd

struct Star: Identifiable, Equatable, Sendable, Decodable {
    let id: String
    let name: String?
    let hip: Int?
    let raDegrees: Double
    let decDegrees: Double
    let magnitude: Double
    let spectralType: String?
    let constellation: String
    var hd: Int? = nil
    var hyg: Int? = nil
    var hr: Int? = nil
    var absoluteMagnitude: Double? = nil
    var colorIndex: Double? = nil
    var distanceParsecs: Double? = nil
    var bayer: String? = nil
    var flamsteed: String? = nil
    var bayerFlamsteed: String? = nil
    var properMotionRA: Double? = nil
    var properMotionDec: Double? = nil
    var component: String? = nil
    var primaryComponent: String? = nil
    var systemBase: String? = nil
    var displayName: String { name ?? id }
    var coordinates: EquatorialCoordinate? {
        try? EquatorialCoordinate(rightAscensionHours: raDegrees / 15, declinationDegrees: decDegrees)
    }
    var constellationAbbreviation: String { constellation }
}

/// Lightweight catalog projection in mean J2000 equatorial axes.
struct StarRenderRecord: Sendable {
    let id: String
    let name: String?
    let hip: Int?
    let hr: Int?
    let magnitude: Double
    let direction: SIMD3<Float>
    let colorIndex: Double?
    let spectralType: String?
    let constellation: String?

    init(id: String, name: String?, hip: Int?, hr: Int?, magnitude: Double, direction: SIMD3<Float>, colorIndex: Double?, spectralType: String?, constellation: String? = nil) {
        self.id = id
        self.name = name
        self.hip = hip
        self.hr = hr
        self.magnitude = magnitude
        self.direction = direction
        self.colorIndex = colorIndex
        self.spectralType = spectralType
        self.constellation = constellation
    }

    init?(star: Star) {
        guard let coordinate = star.coordinates else { return nil }
        self.init(id: star.id, name: star.name, hip: star.hip, hr: star.hr, magnitude: star.magnitude,
                  direction: SIMD3<Float>(CoordinateConverter.equatorialVector(coordinate)), colorIndex: star.colorIndex, spectralType: star.spectralType, constellation: star.constellation)
    }
}
