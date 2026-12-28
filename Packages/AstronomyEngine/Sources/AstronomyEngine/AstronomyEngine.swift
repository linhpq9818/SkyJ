import Foundation
import simd

/// Stateless geometric stellar astronomy using mean sidereal time and IAU 1976 precession.
public struct AstronomyEngine: AstronomyEngineProtocol {
    public init() {}

    public func makeObservationContext(observer: ObserverLocation, date: Date) throws(AstronomyError) -> ObservationContext {
        try ObservationContext(observer: observer, date: date)
    }

    public func observe(
        coordinate: EquatorialCoordinate, context: ObservationContext
    ) throws(AstronomyError) -> ObservationResult {
        observation(coordinate, precession: try context.precessionToDate(from: coordinate.frame), context: context)
    }

    /// Reuse the context and one precession matrix per catalog reference epoch.
    public func observe(
        coordinates: [EquatorialCoordinate], context: ObservationContext
    ) throws(AstronomyError) -> [ObservationResult] {
        var results: [ObservationResult] = []
        results.reserveCapacity(coordinates.count)
        var precessionByFrame: [EquatorialFrame: simd_double3x3] = [:]
        for coordinate in coordinates {
            let precession: simd_double3x3
            if let cached = precessionByFrame[coordinate.frame] {
                precession = cached
            } else {
                precession = try context.precessionToDate(from: coordinate.frame)
                precessionByFrame[coordinate.frame] = precession
            }
            results.append(observation(coordinate, precession: precession, context: context))
        }
        return results
    }

    /// Inverse of the observer rotation and precession, with an explicit output reference frame.
    public func equatorialCoordinate(
        from horizontal: HorizontalCoordinate,
        context: ObservationContext,
        frame: EquatorialFrame = .fk5J2000
    ) throws(AstronomyError) -> EquatorialCoordinate {
        try frame.validate()
        let meanDirection = context.meanEquatorialToLocalTransform.transpose * CoordinateConverter.horizontalVector(horizontal)
        let direction = (try context.precessionToDate(from: frame)).transpose * meanDirection
        return CoordinateConverter.equatorialCoordinate(fromUnitDirection: direction, frame: frame)
    }

    private func observation(
        _ coordinate: EquatorialCoordinate, precession: simd_double3x3, context: ObservationContext
    ) -> ObservationResult {
        let meanDirection = precession * CoordinateConverter.equatorialVector(coordinate)
        let mean = CoordinateConverter.equatorialCoordinate(fromUnitDirection: meanDirection, frame: context.meanFrame)
        let localDirection = simd_normalize(context.meanEquatorialToLocalTransform * meanDirection)
        let horizontal = CoordinateConverter.horizontalCoordinate(fromUnitDirection: localDirection)
        let hourAngle = mean.isRightAscensionDefined
            ? HourAngleCalculator.hourAngle(
                localSiderealTime: context.localMeanSiderealTime,
                normalizedRightAscensionHours: mean.rightAscensionHours
            )
            : nil

        return ObservationResult(horizontal: horizontal, equatorialOfDate: mean, hourAngle: hourAngle, direction: localDirection)
    }
}
