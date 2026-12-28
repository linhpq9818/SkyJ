import Foundation
import AstronomyEngine

/// Persist stable identifiers and fixed J2000 coordinates independently of the bundled catalogs.
struct ObservationTarget: Codable, Hashable, Identifiable, Sendable {
    enum Kind: String, Codable, Hashable, Sendable { case star, deepSky, solarSystem, constellation, meteor, satellite, smallBody }
    let id: String
    let name: String
    let kind: Kind
    let ra: Double?
    let dec: Double?
    let bodyID: String?
    let magnitude: Double?

    init(star: Star) {
        id = "star:" + star.id; name = star.displayName; kind = .star
        ra = star.raDegrees; dec = star.decDegrees; bodyID = nil; magnitude = star.magnitude
    }
    init(object: DeepSkyObject) {
        id = "dso:" + object.id; name = object.title; kind = .deepSky
        ra = object.ra; dec = object.dec; bodyID = nil; magnitude = object.magnitude
    }
    init(body: SolarSystemBody) {
        id = "solar:" + body.rawValue; name = body.localizedName; kind = .solarSystem
        ra = nil; dec = nil; bodyID = body.rawValue; magnitude = nil
    }
    init(satellite: SatelliteOrbit) {
        id = "satellite:" + String(satellite.id); name = satellite.name; kind = .satellite
        ra = nil; dec = nil; bodyID = String(satellite.id); magnitude = nil
    }
    init(smallBody: SmallBodyOrbit) {
        id = "smallBody:" + smallBody.id; name = smallBody.name; kind = .smallBody
        ra = nil; dec = nil; bodyID = smallBody.id; magnitude = nil
    }
    init(id: String, name: String, kind: Kind, coordinate: EquatorialCoordinate, magnitude: Double? = nil) {
        self.id = id; self.name = name; self.kind = kind
        ra = coordinate.rightAscensionDegrees; dec = coordinate.declinationDegrees
        bodyID = nil; self.magnitude = magnitude
    }
    var coordinate: EquatorialCoordinate? {
        guard let ra, let dec else { return nil }
        return try? EquatorialCoordinate(rightAscensionHours: ra / 15, declinationDegrees: dec)
    }
    var body: SolarSystemBody? { bodyID.flatMap(SolarSystemBody.init(rawValue:)) }
}

struct ObservationSession: Codable, Identifiable, Sendable {
    var id = UUID()
    let target: ObservationTarget
    var date: Date
    let observer: ObserverPreference
    var notes: String
    var observed = false
}

struct TelescopeProfile: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    var name: String
    var aperture: Double
    var focalLength: Double
    var eyepiece: Double
    var apparentFOV: Double
    var flipHorizontal = false
    var flipVertical = false
    var binocular = false
    var binocularMagnification: Double? = nil
    var binocularTrueFOV: Double? = nil
    var magnification: Double { binocular ? (binocularMagnification ?? 0) : focalLength / eyepiece }
    var trueFOV: Double { binocular ? (binocularTrueFOV ?? 0) : apparentFOV / magnification }
    var exitPupil: Double { aperture / magnification }
    var valid: Bool {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, aperture.isFinite, aperture > 0 else { return false }
        if binocular { return magnification.isFinite && magnification > 0 && trueFOV.isFinite && (0..<180).contains(trueFOV) && trueFOV > 0 }
        return [focalLength, eyepiece, apparentFOV].allSatisfy { $0.isFinite && $0 > 0 } && apparentFOV < 180 && trueFOV < 180
    }
}
