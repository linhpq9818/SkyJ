public enum AstronomyConstants {
    public static let j2000JulianDate = 2_451_545.0
    public static let unixEpochJulianDate = 2_440_587.5
    public static let modifiedJulianDateOffset = 2_400_000.5
    public static let secondsPerDay = 86_400.0
    public static let daysPerJulianCentury = 36_525.0

    /// 1900-01-01 through the end of 2100 in the UTC-based approximation.
    public static let supportedJulianDates = 2_415_020.5..<2_488_434.5

    // Directions this close to a pole are numerically indistinguishable from the pole.
    static let singularityTolerance = 1e-14

    static func validateObservationJulianDate(_ julianDate: Double) throws(AstronomyError) {
        guard julianDate.isFinite else { throw .nonFiniteInput }
        guard supportedJulianDates.contains(julianDate) else { throw .dateOutOfSupportedRange }
    }
}
