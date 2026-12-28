public enum AngleNormalization {
    public static func normalizeDegrees(_ degrees: Double) throws(AstronomyError) -> Double {
        guard degrees.isFinite else { throw .nonFiniteInput }
        return wrapped(degrees, period: 360)
    }

    public static func normalizeHours(_ hours: Double) throws(AstronomyError) -> Double {
        guard hours.isFinite else { throw .nonFiniteInput }
        return wrapped(hours, period: 24)
    }

    public static func normalizeSignedDegrees(_ degrees: Double) throws(AstronomyError) -> Double {
        guard degrees.isFinite else { throw .nonFiniteInput }
        return signedDegrees(degrees)
    }

    /// Both arguments must be finite; callers validate public inputs before using this helper.
    static func wrapped(_ value: Double, period: Double) -> Double {
        let remainder = value.truncatingRemainder(dividingBy: period)
        let normalized = remainder < 0 ? remainder + period : remainder
        // A tiny negative remainder can round up to exactly the period.
        return normalized >= period || normalized == 0 ? 0 : normalized
    }

    static func signedDegrees(_ degrees: Double) -> Double {
        let remainder = degrees.truncatingRemainder(dividingBy: 360)
        if remainder >= 180 { return remainder - 360 }
        if remainder < -180 { return remainder + 360 }
        return remainder == 0 ? 0 : remainder
    }
}
