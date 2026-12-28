import Foundation
import simd

public enum CoordinateConverter {
    /// Equatorial axes are X toward RA 0h, Y toward RA 6h, Z toward the north celestial pole.
    public static func equatorialVector(_ coordinate: EquatorialCoordinate) -> SIMD3<Double> {
        if !coordinate.isRightAscensionDefined {
            return SIMD3(0, 0, coordinate.declinationDegrees > 0 ? 1 : -1)
        }
        let ra = coordinate.rightAscensionDegrees * (.pi / 180)
        let dec = coordinate.declinationDegrees * (.pi / 180)
        return SIMD3(cos(dec) * cos(ra), cos(dec) * sin(ra), sin(dec))
    }

    public static func equatorialCoordinate(
        from direction: SIMD3<Double>, frame: EquatorialFrame
    ) throws(AstronomyError) -> EquatorialCoordinate {
        try frame.validate()
        return equatorialCoordinate(fromUnitDirection: try CelestialVector.normalized(direction), frame: frame)
    }

    static func equatorialCoordinate(
        fromUnitDirection direction: SIMD3<Double>, frame: EquatorialFrame
    ) -> EquatorialCoordinate {
        let planar = hypot(direction.x, direction.y)
        if planar <= AstronomyConstants.singularityTolerance {
            return EquatorialCoordinate(
                normalizedRightAscensionHours: 0,
                validatedDeclinationDegrees: direction.z > 0 ? 90 : -90,
                frame: frame
            )
        }
        let raHours = AngleNormalization.wrapped(atan2(direction.y, direction.x) * (12 / .pi), period: 24)
        let declination = atan2(direction.z, planar) * (180 / .pi)
        return EquatorialCoordinate(
            normalizedRightAscensionHours: raHours,
            validatedDeclinationDegrees: declination,
            frame: frame
        )
    }

    /// Right-handed East-North-Up (ENU) axes.
    public static func horizontalVector(_ coordinate: HorizontalCoordinate) -> SIMD3<Double> {
        guard let azimuth = coordinate.azimuthDegrees else {
            return SIMD3(0, 0, coordinate.altitudeDegrees > 0 ? 1 : -1)
        }
        let alt = coordinate.altitudeDegrees * (.pi / 180)
        let az = azimuth * (.pi / 180)
        return SIMD3(cos(alt) * sin(az), cos(alt) * cos(az), sin(alt))
    }

    public static func horizontalCoordinate(from direction: SIMD3<Double>) throws(AstronomyError) -> HorizontalCoordinate {
        horizontalCoordinate(fromUnitDirection: try CelestialVector.normalized(direction))
    }

    static func horizontalCoordinate(fromUnitDirection direction: SIMD3<Double>) -> HorizontalCoordinate {
        let planar = hypot(direction.x, direction.y)
        if planar <= AstronomyConstants.singularityTolerance {
            return HorizontalCoordinate(
                validatedAltitudeDegrees: direction.z > 0 ? 90 : -90,
                normalizedAzimuthDegrees: nil
            )
        }
        // Round only numerical noise at the geometric horizon to zero.
        let altitude = abs(direction.z) <= AstronomyConstants.singularityTolerance
            ? 0 : atan2(direction.z, planar) * (180 / .pi)
        let azimuth = AngleNormalization.wrapped(atan2(direction.x, direction.y) * (180 / .pi), period: 360)
        return HorizontalCoordinate(validatedAltitudeDegrees: altitude, normalizedAzimuthDegrees: azimuth)
    }

    /// Rotation from mean equatorial axes of date to the east, north, and up basis.
    static func meanEquatorialToLocalMatrix(
        sineLatitude: Double, cosineLatitude: Double, localSiderealTime: Angle
    ) -> simd_double3x3 {
        let s = sin(localSiderealTime.radians)
        let c = cos(localSiderealTime.radians)
        return simd_double3x3(columns: (
            SIMD3(-s, -sineLatitude * c, cosineLatitude * c),
            SIMD3(c, -sineLatitude * s, cosineLatitude * s),
            SIMD3(0, cosineLatitude, sineLatitude)
        ))
    }
}
