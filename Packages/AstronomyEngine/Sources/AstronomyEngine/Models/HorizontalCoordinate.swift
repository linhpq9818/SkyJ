/// Geometric altitude and true-north clockwise azimuth in degrees.
/// Azimuth is undefined (nil) at the zenith and nadir.
public struct HorizontalCoordinate: Equatable, Sendable {
    public let altitudeDegrees: Double
    public let azimuthDegrees: Double?

    public init(altitudeDegrees: Double, azimuthDegrees: Double?) throws(AstronomyError) {
        guard altitudeDegrees.isFinite, azimuthDegrees?.isFinite ?? true else { throw .nonFiniteInput }
        guard (-90...90).contains(altitudeDegrees) else { throw .altitudeOutOfRange }

        if abs(altitudeDegrees) == 90 {
            self.init(validatedAltitudeDegrees: altitudeDegrees, normalizedAzimuthDegrees: nil)
        } else {
            guard let azimuthDegrees else { throw .undefinedAzimuth }
            self.init(
                validatedAltitudeDegrees: altitudeDegrees,
                normalizedAzimuthDegrees: AngleNormalization.wrapped(azimuthDegrees, period: 360)
            )
        }
    }

    init(validatedAltitudeDegrees: Double, normalizedAzimuthDegrees: Double?) {
        altitudeDegrees = validatedAltitudeDegrees
        azimuthDegrees = normalizedAzimuthDegrees
    }

    /// The geometric horizon itself is included.
    public var isAboveHorizon: Bool { altitudeDegrees >= 0 }
}
