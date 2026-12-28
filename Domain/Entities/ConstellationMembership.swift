import Foundation
import AstronomyEngine
import simd

/// Roman (1987), CDS VI/42. Declination-ordered B1875 intervals.
struct ConstellationMembership: Sendable {
    struct Row: Sendable { let lowerRA: Double; let upperRA: Double; let lowerDec: Double; let abbreviation: String }
    private let rows: [Row]
    init(url: URL?) {
        guard let url, let data = try? String(contentsOf: url, encoding: .utf8) else { rows = []; return }
        rows = data.split(whereSeparator: \.isNewline).compactMap { line in
            let parts = line.split(whereSeparator: \.isWhitespace)
            guard parts.count == 4, let lower = Double(parts[0]), let upper = Double(parts[1]), let dec = Double(parts[2]) else { return nil }
            return Row(lowerRA: lower, upperRA: upper, lowerDec: dec, abbreviation: String(parts[3]))
        }
    }
    func constellation(for coordinate: EquatorialCoordinate) -> String? {
        guard let j2000 = try? PrecessionCalculator.coordinate(coordinate, in: .fk5J2000) else { return nil }
        return constellation(forJ2000Direction: CoordinateConverter.equatorialVector(j2000))
    }

    /// Lookup using a unit direction already in FK5 J2000 equatorial coordinates.
    func constellation(forJ2000Direction j2000: SIMD3<Double>) -> String? {
        let direction = PrecessionCalculator.constellationBoundaryRotation * j2000
        let rawRA = atan2(direction.y, direction.x)*12 / .pi
        let ra = rawRA < 0 ? rawRA+24 : rawRA
        let dec = asin(max(-1,min(1,direction.z)))*180 / .pi
        return rows.first { dec >= $0.lowerDec && ra >= $0.lowerRA && ra < $0.upperRA }?.abbreviation
    }
}
