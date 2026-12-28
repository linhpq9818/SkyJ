import XCTest
import simd
import AstronomyEngine

final class VectorTests: XCTestCase {
    private func assertVector(_ actual: SIMD3<Double>, _ expected: SIMD3<Double>, file: StaticString = #filePath, line: UInt = #line) {
        for index in 0..<3 {
            XCTAssertEqual(actual[index], expected[index], accuracy: 1e-12, file: file, line: line)
        }
        XCTAssertEqual(simd_length(actual), 1, accuracy: 1e-12, file: file, line: line)
    }

    func testHorizontalCardinalDirectionsENU() throws {
        let examples: [(Double, Double?, SIMD3<Double>)] = [
            (0, 0, SIMD3(0, 1, 0)),
            (0, 90, SIMD3(1, 0, 0)),
            (0, 180, SIMD3(0, -1, 0)),
            (0, 270, SIMD3(-1, 0, 0)),
            (90, nil, SIMD3(0, 0, 1)),
            (-90, nil, SIMD3(0, 0, -1))
        ]
        for (alt, az, expected) in examples {
            let horizontal = try HorizontalCoordinate(altitudeDegrees: alt, azimuthDegrees: az)
            let direction = CoordinateConverter.horizontalVector(horizontal)
            assertVector(direction, expected)
            let recovered = try CoordinateConverter.horizontalCoordinate(from: expected)
            XCTAssertEqual(recovered.altitudeDegrees, alt, accuracy: 1e-12)
            if let az {
                XCTAssertEqual(try XCTUnwrap(recovered.azimuthDegrees), az, accuracy: 1e-12)
            } else {
                XCTAssertNil(recovered.azimuthDegrees)
            }
        }
    }

    func testEquatorialVectorsAndUndefinedPoleRightAscension() throws {
        for (ra, dec, expected) in [
            (0.0, 0.0, SIMD3<Double>(1, 0, 0)),
            (6.0, 0.0, SIMD3<Double>(0, 1, 0)),
            (12.0, 0.0, SIMD3<Double>(-1, 0, 0)),
            (5.0, 90.0, SIMD3<Double>(0, 0, 1)),
            (8.0, -90.0, SIMD3<Double>(0, 0, -1))
        ] {
            let coordinate = try EquatorialCoordinate(rightAscensionHours: ra, declinationDegrees: dec)
            assertVector(CoordinateConverter.equatorialVector(coordinate), expected)
            let recovered = try CoordinateConverter.equatorialCoordinate(from: expected, frame: .fk5J2000)
            XCTAssertEqual(recovered.declinationDegrees, dec, accuracy: 1e-12)
            if abs(dec) == 90 {
                XCTAssertFalse(recovered.isRightAscensionDefined)
                XCTAssertEqual(recovered.rightAscensionHours, 0)
            } else {
                XCTAssertEqual(recovered.rightAscensionHours, ra, accuracy: 1e-12)
            }
        }
    }

    func testVectorNormalizationWithExtremeFiniteMagnitudes() throws {
        let expected = SIMD3<Double>(1 / sqrt(2), -1 / sqrt(2), 0)
        for magnitude in [1e-300, 1.0, 1e300, Double.greatestFiniteMagnitude] {
            assertVector(try CelestialVector.normalized(SIMD3(magnitude, -magnitude, 0)), expected)
        }
        XCTAssertEqual(try CelestialVector.dotProduct(SIMD3(2, 0, 0), SIMD3(0, 1, 0)), 0)
        XCTAssertEqual(try CelestialVector.dotProduct(SIMD3(2, 0, 0), SIMD3(-3, 0, 0)), -1)
    }

    func testRejectsZeroAndInvalidDirections() {
        XCTAssertThrowsError(try CelestialVector.normalized(.zero)) { error in
            XCTAssertEqual(error as? AstronomyError, .invalidVector)
        }
        for direction in [SIMD3<Double>(.nan, 0, 1), SIMD3(.infinity, 0, 1)] {
            XCTAssertThrowsError(try CelestialVector.normalized(direction))
            XCTAssertThrowsError(try CoordinateConverter.horizontalCoordinate(from: direction))
            XCTAssertThrowsError(try CoordinateConverter.equatorialCoordinate(from: direction, frame: .fk5J2000))
        }
        XCTAssertThrowsError(try AngularDistanceCalculator.betweenVectors(.zero, SIMD3(1, 0, 0)))
    }

    func testCoordinateValidationAndNormalization() throws {
        XCTAssertThrowsError(try EquatorialCoordinate(rightAscensionHours: .infinity, declinationDegrees: 0))
        XCTAssertThrowsError(try EquatorialCoordinate(rightAscensionHours: 1, declinationDegrees: 91))
        XCTAssertThrowsError(try EquatorialCoordinate(rightAscensionHours: 1, declinationDegrees: 0, frame: .fk5MeanEquatorAndEquinox(julianDate: .nan)))
        XCTAssertThrowsError(try HorizontalCoordinate(altitudeDegrees: -91, azimuthDegrees: 0))
        XCTAssertThrowsError(try HorizontalCoordinate(altitudeDegrees: 0, azimuthDegrees: nil))
        XCTAssertThrowsError(try HorizontalCoordinate(altitudeDegrees: 90, azimuthDegrees: .infinity))
        XCTAssertEqual(try EquatorialCoordinate(rightAscensionHours: -25, declinationDegrees: 0).rightAscensionHours, 23)
        XCTAssertEqual(try HorizontalCoordinate(altitudeDegrees: 0, azimuthDegrees: 725).azimuthDegrees, 5)
        XCTAssertNil(try HorizontalCoordinate(altitudeDegrees: 90, azimuthDegrees: 97).azimuthDegrees)
        let wrapped = try ObserverLocation(latitudeDegrees: 21, longitudeDegrees: 465)
        XCTAssertEqual(wrapped.longitudeDegrees, 105)
        XCTAssertEqual(try ObserverLocation(latitudeDegrees: 0, longitudeDegrees: 180).longitude, -180)
        XCTAssertEqual(try ObserverLocation(latitudeDegrees: 0, longitudeDegrees: -181).longitude, 179)
        // The Phase 1 manual-entry initializer retains its validation range.
        XCTAssertNil(ObserverLocation(latitude: 0, longitude: 181))
        XCTAssertThrowsError(try ObserverLocation(latitudeDegrees: -90.01, longitudeDegrees: 0))
        XCTAssertThrowsError(try ObserverLocation(latitudeDegrees: 0, longitudeDegrees: .nan))
    }
}
