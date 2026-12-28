import XCTest
import AstronomyEngine

final class AngleTests: XCTestCase {
    func testUnitConversions() throws {
        let halfTurn = try Angle(degrees: 180)
        XCTAssertEqual(halfTurn.radians, .pi, accuracy: 1e-15)
        XCTAssertEqual(halfTurn.hours, 12, accuracy: 1e-15)
        let quarterTurn = try Angle(radians: .pi / 2)
        XCTAssertEqual(quarterTurn.degrees, 90, accuracy: 1e-14)
        XCTAssertEqual(quarterTurn.hours, 6, accuracy: 1e-14)
        let sixHours = try Angle(hours: 6)
        XCTAssertEqual(sixHours.degrees, 90)
        XCTAssertEqual(sixHours.radians, .pi / 2, accuracy: 1e-15)
    }

    func testNormalizeDegreesAndHours() throws {
        XCTAssertEqual(try AngleNormalization.normalizeDegrees(-720.5), 359.5)
        XCTAssertEqual(try AngleNormalization.normalizeDegrees(763), 43)
        XCTAssertEqual(try AngleNormalization.normalizeDegrees(360), 0)
        XCTAssertEqual(try AngleNormalization.normalizeDegrees(-360), 0)
        XCTAssertEqual(try AngleNormalization.normalizeHours(-1), 23)
        XCTAssertEqual(try AngleNormalization.normalizeHours(72.5), 0.5)
        XCTAssertEqual(try AngleNormalization.normalizeHours(24), 0)
        XCTAssertEqual(try AngleNormalization.normalizeDegrees(-Double.leastNonzeroMagnitude), 0)
        let extreme = try AngleNormalization.normalizeHours(Double.greatestFiniteMagnitude)
        XCTAssertTrue((0..<24).contains(extreme))
    }

    func testSignedNormalizationAndDifferenceAcrossWrap() throws {
        XCTAssertEqual(try AngleNormalization.normalizeSignedDegrees(180), -180)
        XCTAssertEqual(try AngleNormalization.normalizeSignedDegrees(-180), -180)
        XCTAssertEqual(try AngleNormalization.normalizeSignedDegrees(1000), -80)
        let first = try Angle(degrees: 359)
        let second = try Angle(degrees: 1)
        XCTAssertEqual(second.signedDifference(from: first).degrees, 2)
        XCTAssertEqual(first.signedDifference(from: second).degrees, -2)
        XCTAssertEqual(first.signed.degrees, -1)
        XCTAssertEqual(try AngleNormalization.normalizeSignedDegrees(-1e-200), -1e-200)
        XCTAssertEqual(try Angle(degrees: -1e-200).signedDifference(from: Angle(degrees: 0)).degrees, -1e-200)
    }

    func testSafeInverseTrigonometryOnlyCorrectsRoundingError() throws {
        XCTAssertEqual(try Angle.safeAsin(1 + Double.ulpOfOne).degrees, 90)
        XCTAssertEqual(try Angle.safeAcos(-1 - Double.ulpOfOne).degrees, 180)
        XCTAssertEqual(try Angle.safeAsin(0.5).degrees, 30, accuracy: 1e-12)
        XCTAssertThrowsError(try Angle.safeAcos(1.01)) { error in
            XCTAssertEqual(error as? AstronomyError, .invalidTrigonometricInput)
        }
        XCTAssertThrowsError(try Angle.safeAsin(.nan))
    }

    func testRejectsNonFiniteInputsAndOverflow() {
        for value in [Double.nan, .infinity, -.infinity] {
            XCTAssertThrowsError(try Angle(degrees: value))
            XCTAssertThrowsError(try Angle(radians: value))
            XCTAssertThrowsError(try Angle(hours: value))
            XCTAssertThrowsError(try AngleNormalization.normalizeDegrees(value))
            XCTAssertThrowsError(try AngleNormalization.normalizeHours(value))
            XCTAssertThrowsError(try AngleNormalization.normalizeSignedDegrees(value))
        }
        XCTAssertThrowsError(try Angle(hours: .greatestFiniteMagnitude))
        XCTAssertThrowsError(try Angle(radians: .greatestFiniteMagnitude))
    }
}
