import Foundation
import simd

public enum CelestialVector {
    /// Scale by the largest component first, allowing even extremely small or large finite vectors.
    public static func normalized(_ direction: SIMD3<Double>) throws(AstronomyError) -> SIMD3<Double> {
        guard direction.x.isFinite, direction.y.isFinite, direction.z.isFinite else {
            throw .nonFiniteInput
        }
        let scale = max(abs(direction.x), max(abs(direction.y), abs(direction.z)))
        guard scale > 0 else { throw .invalidVector }
        let scaled = direction / scale
        return scaled / simd_length(scaled)
    }

    /// Dot product of unit directions (input magnitude is ignored).
    public static func dotProduct(_ first: SIMD3<Double>, _ second: SIMD3<Double>) throws(AstronomyError) -> Double {
        let a = try normalized(first)
        let b = try normalized(second)
        return min(1, max(-1, simd_dot(a, b)))
    }
}
