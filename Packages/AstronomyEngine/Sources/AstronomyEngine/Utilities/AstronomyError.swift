public enum AstronomyError: Error, Equatable, Sendable {
    case nonFiniteInput
    case declinationOutOfRange
    case altitudeOutOfRange
    case undefinedAzimuth
    case invalidVector
    case invalidTrigonometricInput
    case dateOutOfSupportedRange
    case incompatibleEquatorialFrames
}
