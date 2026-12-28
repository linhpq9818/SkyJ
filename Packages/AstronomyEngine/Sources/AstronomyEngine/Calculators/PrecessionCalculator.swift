import Foundation
import simd

public enum PrecessionCalculator {
    /// IAU 1976 (Lieske) accumulated precession from the mean FK5 J2000.0 axes to the mean axes of date.
    /// TT is approximated with the supplied UTC-based Julian date.
    public static func fromJ2000(julianDate: Double) throws(AstronomyError) -> simd_double3x3 {
        try AstronomyConstants.validateObservationJulianDate(julianDate)
        return meanRotation(julianDate: julianDate)
    }

    /// Mean FK5 approximation to the historical B1875 boundary equinox.
    /// Besselian epoch JD = 2415020.31352 + (1875-1900)*365.242198781.
    public static var constellationBoundaryRotation: simd_double3x3 {
        meanRotation(julianDate: 2415020.31352 - 25 * 365.242198781)
    }

    private static func meanRotation(julianDate: Double) -> simd_double3x3 {
        let t = (julianDate - AstronomyConstants.j2000JulianDate) / AstronomyConstants.daysPerJulianCentury
        let t2 = t * t
        let t3 = t2 * t
        let arcsecondsToRadians = Double.pi / (180 * 3600)
        let zeta = (2306.2181 * t + 0.30188 * t2 + 0.017998 * t3) * arcsecondsToRadians
        let z = (2306.2181 * t + 1.09468 * t2 + 0.018203 * t3) * arcsecondsToRadians
        let theta = (2004.3109 * t - 0.42665 * t2 - 0.041833 * t3) * arcsecondsToRadians

        // Active rotations on column vectors: Rz(z) * Ry(-theta) * Rz(zeta).
        let aroundZeta = simd_double3x3(columns: (
            SIMD3(cos(zeta), sin(zeta), 0), SIMD3(-sin(zeta), cos(zeta), 0), SIMD3(0, 0, 1)
        ))
        let aroundTheta = simd_double3x3(columns: (
            SIMD3(cos(theta), 0, sin(theta)), SIMD3(0, 1, 0), SIMD3(-sin(theta), 0, cos(theta))
        ))
        let aroundZ = simd_double3x3(columns: (
            SIMD3(cos(z), sin(z), 0), SIMD3(-sin(z), cos(z), 0), SIMD3(0, 0, 1)
        ))
        return aroundZ * aroundTheta * aroundZeta
    }

    /// Rotate between two supported mean FK5 reference equinoxes through the common J2000 basis.
    public static func rotation(
        from source: EquatorialFrame, to destination: EquatorialFrame
    ) throws(AstronomyError) -> simd_double3x3 {
        try source.validate()
        try destination.validate()
        if source.referenceJulianDate == destination.referenceJulianDate { return matrix_identity_double3x3 }
        let sourceMatrix = try fromJ2000(julianDate: source.referenceJulianDate)
        let destinationMatrix = try fromJ2000(julianDate: destination.referenceJulianDate)
        return destinationMatrix * sourceMatrix.transpose
    }

    public static func coordinate(
        _ coordinate: EquatorialCoordinate, in destination: EquatorialFrame
    ) throws(AstronomyError) -> EquatorialCoordinate {
        let transform = try rotation(from: coordinate.frame, to: destination)
        let direction = transform * CoordinateConverter.equatorialVector(coordinate)
        return CoordinateConverter.equatorialCoordinate(fromUnitDirection: direction, frame: destination)
    }
}
