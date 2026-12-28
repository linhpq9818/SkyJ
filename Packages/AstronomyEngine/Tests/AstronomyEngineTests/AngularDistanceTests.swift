import XCTest
import AstronomyEngine

final class AngularDistanceTests: XCTestCase {
    func testIdenticalOrthogonalAndAntipodalDirections() throws {
        let x = SIMD3<Double>(1, 0, 0)
        XCTAssertEqual(try AngularDistanceCalculator.betweenVectors(x, x).degrees, 0, accuracy: 1e-12)
        XCTAssertEqual(try AngularDistanceCalculator.betweenVectors(x, SIMD3(0, 1, 0)).degrees, 90, accuracy: 1e-12)
        XCTAssertEqual(try AngularDistanceCalculator.betweenVectors(x, -x).radians, .pi, accuracy: 1e-15)
    }

    func testTinyAndNearlyAntipodalAngles() throws {
        let first = SIMD3<Double>(1, 0, 0)
        let epsilon = 1e-12
        let nearby = SIMD3<Double>(cos(epsilon), sin(epsilon), 0)
        let separation = try AngularDistanceCalculator.betweenVectors(first, nearby)
        XCTAssertEqual(separation.radians, epsilon, accuracy: 1e-24)
        let almostOpposite = try AngularDistanceCalculator.betweenVectors(first, -nearby)
        XCTAssertEqual(almostOpposite.radians, .pi - epsilon, accuracy: 1e-15)
        let minuscule = try AngularDistanceCalculator.betweenVectors(first, SIMD3(1, 1e-200, 0))
        XCTAssertEqual(minuscule.radians, 1e-200, accuracy: 1e-213)
    }

    func testEquatorialAndHorizontalWraparound() throws {
        let a = try EquatorialCoordinate(rightAscensionHours: 359.0 / 15, declinationDegrees: 0)
        let b = try EquatorialCoordinate(rightAscensionHours: 1.0 / 15, declinationDegrees: 0)
        XCTAssertEqual(try AngularDistanceCalculator.betweenEquatorial(a, b).degrees, 2, accuracy: 1e-11)

        let h1 = try HorizontalCoordinate(altitudeDegrees: 0, azimuthDegrees: 359)
        let h2 = try HorizontalCoordinate(altitudeDegrees: 0, azimuthDegrees: 1)
        XCTAssertEqual(AngularDistanceCalculator.betweenHorizontal(h1, h2).degrees, 2, accuracy: 1e-11)

        let otherEpoch = try EquatorialCoordinate(
            rightAscensionHours: 1, declinationDegrees: 0,
            frame: .fk5MeanEquatorAndEquinox(julianDate: 2_460_000)
        )
        XCTAssertThrowsError(try AngularDistanceCalculator.betweenEquatorial(a, otherEpoch)) { error in
            XCTAssertEqual(error as? AstronomyError, .incompatibleEquatorialFrames)
        }
    }
}
