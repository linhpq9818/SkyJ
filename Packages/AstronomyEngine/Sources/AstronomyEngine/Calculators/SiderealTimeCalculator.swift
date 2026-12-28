import Foundation

/// Mean sidereal rotation consistent with the IAU 1976/FK5 equinox of date.
public enum SiderealTimeCalculator {
    /// Meeus, Astronomical Algorithms, chapter 12 (IAU 1982 GMST).
    /// Fractional rotations are evaluated separately to retain precision.
    public static func greenwichMeanSiderealTime(julianDate: Double) throws(AstronomyError) -> Angle {
        try AstronomyConstants.validateObservationJulianDate(julianDate)
        let days = julianDate - AstronomyConstants.j2000JulianDate
        let t = days / AstronomyConstants.daysPerJulianCentury
        let degrees = 280.46061837
            + 360 * days.truncatingRemainder(dividingBy: 1)
            + 0.98564736629 * days
            + 0.000387933 * t * t
            - t * t * t / 38_710_000
        return Angle(validatedDegrees: AngleNormalization.wrapped(degrees, period: 360))
    }

    /// East longitude advances local mean sidereal time.
    public static func localMeanSiderealTime(
        julianDate: Double, longitudeDegrees: Double
    ) throws(AstronomyError) -> Angle {
        let greenwich = try greenwichMeanSiderealTime(julianDate: julianDate)
        let longitude = try AngleNormalization.normalizeSignedDegrees(longitudeDegrees)
        return Angle(validatedDegrees: AngleNormalization.wrapped(greenwich.degrees + longitude, period: 360))
    }
}
