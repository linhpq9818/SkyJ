/// Both cases describe mean FK5 equatorial axes. The associated Julian date is the reference equinox.
public enum EquatorialFrame: Hashable, Sendable {
    case fk5J2000
    case fk5MeanEquatorAndEquinox(julianDate: Double)

    public var referenceJulianDate: Double {
        switch self {
        case .fk5J2000: AstronomyConstants.j2000JulianDate
        case let .fk5MeanEquatorAndEquinox(julianDate): julianDate
        }
    }

    func validate() throws(AstronomyError) {
        try AstronomyConstants.validateObservationJulianDate(referenceJulianDate)
    }
}

public struct EquatorialCoordinate: Equatable, Sendable {
    public let rightAscensionHours: Double
    public let declinationDegrees: Double
    public let frame: EquatorialFrame

    public init(
        rightAscensionHours: Double,
        declinationDegrees: Double,
        frame: EquatorialFrame = .fk5J2000
    ) throws(AstronomyError) {
        guard rightAscensionHours.isFinite, declinationDegrees.isFinite else { throw .nonFiniteInput }
        guard (-90...90).contains(declinationDegrees) else { throw .declinationOutOfRange }
        try frame.validate()
        self.init(
            normalizedRightAscensionHours: AngleNormalization.wrapped(rightAscensionHours, period: 24),
            validatedDeclinationDegrees: declinationDegrees,
            frame: frame
        )
    }

    init(normalizedRightAscensionHours: Double, validatedDeclinationDegrees: Double, frame: EquatorialFrame) {
        // Right ascension has no physical meaning at either celestial pole.
        rightAscensionHours = abs(validatedDeclinationDegrees) == 90 ? 0 : normalizedRightAscensionHours
        declinationDegrees = validatedDeclinationDegrees
        self.frame = frame
    }

    public var rightAscensionDegrees: Double { rightAscensionHours * 15 }
    public var isRightAscensionDefined: Bool { abs(declinationDegrees) < 90 }
}
