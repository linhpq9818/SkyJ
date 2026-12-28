import Foundation
import simd

/// Immutable observer- and time-dependent values reused for every direction at this instant.
public struct ObservationContext: Sendable {
    public let observer: ObserverLocation
    public let date: Date
    public let julianDate: Double
    public let julianCenturies: Double
    public let greenwichMeanSiderealTime: Angle
    public let localMeanSiderealTime: Angle
    public let latitudeRadians: Double
    public let sineLatitude: Double
    public let cosineLatitude: Double
    /// J2000 equatorial direction -> mean equatorial direction of date.
    public let precessionTransform: simd_double3x3
    /// Mean equatorial direction of date -> ENU direction.
    public let meanEquatorialToLocalTransform: simd_double3x3
    /// J2000 equatorial direction -> ENU direction, ready for bulk vector transformation.
    public let equatorialToLocalTransform: simd_double3x3

    public var meanFrame: EquatorialFrame { .fk5MeanEquatorAndEquinox(julianDate: julianDate) }

    init(observer: ObserverLocation, date: Date) throws(AstronomyError) {
        self.observer = observer
        self.date = date
        julianDate = try JulianDateCalculator.julianDate(from: date)
        try AstronomyConstants.validateObservationJulianDate(julianDate)
        julianCenturies = try JulianDateCalculator.julianCenturiesSinceJ2000(julianDate: julianDate)
        greenwichMeanSiderealTime = try SiderealTimeCalculator.greenwichMeanSiderealTime(julianDate: julianDate)
        localMeanSiderealTime = Angle(validatedDegrees: AngleNormalization.wrapped(
            greenwichMeanSiderealTime.degrees + observer.longitudeDegrees, period: 360
        ))
        latitudeRadians = observer.latitudeDegrees * (.pi / 180)
        sineLatitude = sin(latitudeRadians)
        cosineLatitude = cos(latitudeRadians)
        precessionTransform = try PrecessionCalculator.fromJ2000(julianDate: julianDate)
        meanEquatorialToLocalTransform = CoordinateConverter.meanEquatorialToLocalMatrix(
            sineLatitude: sineLatitude, cosineLatitude: cosineLatitude, localSiderealTime: localMeanSiderealTime
        )
        equatorialToLocalTransform = meanEquatorialToLocalTransform * precessionTransform
    }

    func precessionToDate(from frame: EquatorialFrame) throws(AstronomyError) -> simd_double3x3 {
        if frame.referenceJulianDate == julianDate { return matrix_identity_double3x3 }
        if frame.referenceJulianDate == AstronomyConstants.j2000JulianDate { return precessionTransform }
        return precessionTransform * (try PrecessionCalculator.fromJ2000(julianDate: frame.referenceJulianDate)).transpose
    }
}
