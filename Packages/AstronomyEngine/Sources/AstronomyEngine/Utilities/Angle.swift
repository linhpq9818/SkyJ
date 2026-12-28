import Foundation

/// An immutable finite angle with explicit unit initializers.
public struct Angle: Equatable, Sendable {
    public let degrees: Double

    public init(degrees: Double) throws(AstronomyError) {
        guard degrees.isFinite else { throw .nonFiniteInput }
        self.degrees = degrees
    }

    public init(radians: Double) throws(AstronomyError) {
        try self.init(degrees: radians * (180 / .pi))
    }

    public init(hours: Double) throws(AstronomyError) {
        try self.init(degrees: hours * 15)
    }

    init(validatedDegrees: Double) {
        degrees = validatedDegrees
    }

    public var radians: Double { degrees * (.pi / 180) }
    public var hours: Double { degrees / 15 }

    public var normalized: Angle {
        Angle(validatedDegrees: AngleNormalization.wrapped(degrees, period: 360))
    }

    public var signed: Angle {
        Angle(validatedDegrees: AngleNormalization.signedDegrees(degrees))
    }

    /// Signed self minus reference, with both angles reduced before subtraction.
    public func signedDifference(from reference: Angle) -> Angle {
        Angle(validatedDegrees: AngleNormalization.signedDegrees(
            signed.degrees - reference.signed.degrees
        ))
    }

    public static func safeAsin(_ value: Double) throws(AstronomyError) -> Angle {
        try Angle(radians: asin(clampedTrigonometricInput(value)))
    }

    public static func safeAcos(_ value: Double) throws(AstronomyError) -> Angle {
        try Angle(radians: acos(clampedTrigonometricInput(value)))
    }

    private static func clampedTrigonometricInput(_ value: Double) throws(AstronomyError) -> Double {
        guard value.isFinite else { throw .nonFiniteInput }
        let tolerance = 8 * Double.ulpOfOne
        guard abs(value) <= 1 + tolerance else { throw .invalidTrigonometricInput }
        return min(1, max(-1, value))
    }
}
