import XCTest
import simd
import AstronomyEngine

final class PrecessionTests: XCTestCase {
    func testIdentityAtJ2000() throws {
        let matrix = try PrecessionCalculator.fromJ2000(julianDate: AstronomyConstants.j2000JulianDate)
        for column in 0..<3 {
            for row in 0..<3 {
                XCTAssertEqual(matrix[column, row], column == row ? 1 : 0, accuracy: 1e-15)
            }
        }
    }

    func testPublishedSOFAPrecessionMatrix() throws {
        // ERFA/SOFA pmat76 validation; expected row-major values.
        let expected: [[Double]] = [
            [0.9999995504328350733, 0.0008696632209480961, 0.0003779153474959888],
            [-0.0008696632209485112, 0.9999996218428560614, -0.00000016432847761118864],
            [-0.0003779153474950335, -0.00000016433067461473669, 0.9999999285899790119]
        ]
        let matrix = try PrecessionCalculator.fromJ2000(julianDate: 2_400_000.5 + 50_123.9999)
        for row in 0..<3 {
            for column in 0..<3 {
                XCTAssertEqual(matrix[column, row], expected[row][column], accuracy: 1e-12)
            }
        }
        XCTAssertEqual(simd_determinant(matrix), 1, accuracy: 1e-12)
    }

    func testPrecessionBeforeAndAfterJ2000AndInverse() throws {
        let star = try EquatorialCoordinate(rightAscensionHours: 6.75, declinationDegrees: -16.7)
        for jd in [2_415_020.5, 2_433_282.5, 2_469_807.5, 2_488_433.5] {
            let frame = EquatorialFrame.fk5MeanEquatorAndEquinox(julianDate: jd)
            let transformed = try PrecessionCalculator.coordinate(star, in: frame)
            XCTAssertEqual(transformed.frame, frame)
            XCTAssertGreaterThan(abs(transformed.rightAscensionDegrees - star.rightAscensionDegrees), 0.1)
            let restored = try PrecessionCalculator.coordinate(transformed, in: .fk5J2000)
            XCTAssertLessThan(try AngularDistanceCalculator.betweenEquatorial(star, restored).degrees, 1e-10)

            let forward = try PrecessionCalculator.rotation(from: .fk5J2000, to: frame)
            let inverse = try PrecessionCalculator.rotation(from: frame, to: .fk5J2000)
            let identity = inverse * forward
            for column in 0..<3 {
                for row in 0..<3 {
                    XCTAssertEqual(identity[column, row], column == row ? 1 : 0, accuracy: 1e-12)
                }
            }
        }
    }

    func testSupportedDateBounds() throws {
        XCTAssertNoThrow(try PrecessionCalculator.fromJ2000(julianDate: 2_415_020.5))
        XCTAssertNoThrow(try PrecessionCalculator.fromJ2000(julianDate: 2_488_433.5))
        XCTAssertThrowsError(try PrecessionCalculator.fromJ2000(julianDate: 2_415_020.4)) { error in
            XCTAssertEqual(error as? AstronomyError, .dateOutOfSupportedRange)
        }
        XCTAssertThrowsError(try PrecessionCalculator.fromJ2000(julianDate: 2_488_434.5))
    }
}
