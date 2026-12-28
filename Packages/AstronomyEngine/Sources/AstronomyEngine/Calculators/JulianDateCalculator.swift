import Foundation

/// Foundation Date is an absolute Unix-time instant. The Julian date here uses UTC as its input scale.
public enum JulianDateCalculator {
    public static func julianDate(from date: Date) throws(AstronomyError) -> Double {
        let seconds = date.timeIntervalSince1970
        guard seconds.isFinite else { throw .nonFiniteInput }
        let julianDate = seconds / AstronomyConstants.secondsPerDay + AstronomyConstants.unixEpochJulianDate
        guard julianDate.isFinite else { throw .nonFiniteInput }
        return julianDate
    }

    public static func date(fromJulianDate julianDate: Double) throws(AstronomyError) -> Date {
        guard julianDate.isFinite else { throw .nonFiniteInput }
        let seconds = (julianDate - AstronomyConstants.unixEpochJulianDate) * AstronomyConstants.secondsPerDay
        guard seconds.isFinite else { throw .nonFiniteInput }
        return Date(timeIntervalSince1970: seconds)
    }

    public static func modifiedJulianDate(from julianDate: Double) throws(AstronomyError) -> Double {
        guard julianDate.isFinite else { throw .nonFiniteInput }
        return julianDate - AstronomyConstants.modifiedJulianDateOffset
    }

    public static func daysSinceJ2000(julianDate: Double) throws(AstronomyError) -> Double {
        guard julianDate.isFinite else { throw .nonFiniteInput }
        return julianDate - AstronomyConstants.j2000JulianDate
    }

    public static func julianCenturiesSinceJ2000(julianDate: Double) throws(AstronomyError) -> Double {
        try daysSinceJ2000(julianDate: julianDate) / AstronomyConstants.daysPerJulianCentury
    }
}
