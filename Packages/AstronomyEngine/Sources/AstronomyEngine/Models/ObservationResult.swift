public struct ObservationResult: Sendable {
    public let horizontal: HorizontalCoordinate
    public let equatorialOfDate: EquatorialCoordinate
    /// Signed hour angle of the mean direction of date; nil at a celestial pole.
    public let hourAngle: Angle?
    /// Normalized local East-North-Up direction.
    public let direction: SIMD3<Double>

    public var altitudeDegrees: Double { horizontal.altitudeDegrees }
    public var azimuthDegrees: Double? { horizontal.azimuthDegrees }
    public var isAboveHorizon: Bool { horizontal.isAboveHorizon }
    public var hourAngleDegrees: Double? { hourAngle?.degrees }
    public var hourAngleHours: Double? { hourAngle?.hours }
    public var hourAngleRadians: Double? { hourAngle?.radians }
}
