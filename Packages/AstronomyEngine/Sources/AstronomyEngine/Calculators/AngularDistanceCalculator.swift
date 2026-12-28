import Foundation
import simd

public enum AngularDistanceCalculator {
    public static func betweenEquatorial(
        _ first: EquatorialCoordinate, _ second: EquatorialCoordinate
    ) throws(AstronomyError) -> Angle {
        guard first.frame.referenceJulianDate == second.frame.referenceJulianDate else {
            throw .incompatibleEquatorialFrames
        }
        return try betweenVectors(
            CoordinateConverter.equatorialVector(first), CoordinateConverter.equatorialVector(second)
        )
    }

    public static func betweenHorizontal(
        _ first: HorizontalCoordinate, _ second: HorizontalCoordinate
    ) -> Angle {
        separation(
            CoordinateConverter.horizontalVector(first), CoordinateConverter.horizontalVector(second)
        )
    }

    public static func betweenVectors(
        _ first: SIMD3<Double>, _ second: SIMD3<Double>
    ) throws(AstronomyError) -> Angle {
        separation(try CelestialVector.normalized(first), try CelestialVector.normalized(second))
    }

    /// atan2(|a × b|, a · b) is well conditioned near zero and pi.
    private static func separation(_ first: SIMD3<Double>, _ second: SIMD3<Double>) -> Angle {
        let cross = simd_cross(first, second)
        let sine = hypot(hypot(cross.x, cross.y), cross.z)
        let cosine = simd_dot(first, second)
        return Angle(validatedDegrees: atan2(sine, cosine) * (180 / .pi))
    }
}
