public enum HourAngleCalculator {
    /// Signed hour angle, positive westward, in [-12h, 12h).
    public static func localHourAngle(
        localSiderealTime: Angle, rightAscensionHours: Double
    ) throws(AstronomyError) -> Angle {
        let rightAscension = try AngleNormalization.normalizeHours(rightAscensionHours)
        return hourAngle(localSiderealTime: localSiderealTime, normalizedRightAscensionHours: rightAscension)
    }

    static func hourAngle(localSiderealTime: Angle, normalizedRightAscensionHours: Double) -> Angle {
        Angle(validatedDegrees: AngleNormalization.signedDegrees(
            localSiderealTime.normalized.degrees - normalizedRightAscensionHours * 15
        ))
    }
}
