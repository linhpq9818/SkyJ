import Foundation
import XCTest
import AstronomyEngine

final class JulianDateTests: XCTestCase {
    func testEpochReferenceValues() throws {
        XCTAssertEqual(try JulianDateCalculator.julianDate(from: Date(timeIntervalSince1970: 0)), 2_440_587.5)
        XCTAssertEqual(
            try JulianDateCalculator.julianDate(from: Date(timeIntervalSince1970: 946_728_000)),
            2_451_545.0
        )
        XCTAssertEqual(try JulianDateCalculator.modifiedJulianDate(from: 2_451_545), 51_544.5)
        XCTAssertEqual(try JulianDateCalculator.daysSinceJ2000(julianDate: 2_451_545), 0)
        XCTAssertEqual(try JulianDateCalculator.julianCenturiesSinceJ2000(julianDate: 2_488_070), 1)
    }

    func testLeapDaysAndDatesBefore1970AndAfter2038() throws {
        // Gregorian civil dates, represented by known Unix timestamps.
        let references: [(Double, Double)] = [
            (-2_208_988_800, 2_415_020.5), // 1900-01-01, common century year
            (-2_077_747_200, 2_416_539.5), // 1904-02-29
            (-631_152_000, 2_433_282.5),  // 1950-01-01
            (951_782_400, 2_451_603.5),   // 2000-02-29
            (2_214_086_400, 2_466_213.5), // 2040-02-29
            (4_133_894_400, 2_488_433.5), // 2100-12-31, common century year
        ]
        for (timestamp, expected) in references {
            XCTAssertEqual(try JulianDateCalculator.julianDate(from: Date(timeIntervalSince1970: timestamp)), expected)
            XCTAssertEqual(try JulianDateCalculator.date(fromJulianDate: expected).timeIntervalSince1970, timestamp)
        }
        XCTAssertEqual(
            try JulianDateCalculator.julianDate(from: Date(timeIntervalSince1970: -2_203_891_200))
                - JulianDateCalculator.julianDate(from: Date(timeIntervalSince1970: -2_203_977_600)),
            1
        )
    }

    func testRoundTripIncludingFractionalSeconds() throws {
        for timestamp in [-2_208_988_799.1234, -0.25, 0.1, 946_728_000.123456, 4_133_980_799.5] {
            let date = Date(timeIntervalSince1970: timestamp)
            let jd = try JulianDateCalculator.julianDate(from: date)
            let restored = try JulianDateCalculator.date(fromJulianDate: jd)
            XCTAssertEqual(restored.timeIntervalSince1970, timestamp, accuracy: 0.000_1)
        }
    }

    func testInvalidDatesAndJulianInput() throws {
        XCTAssertThrowsError(try JulianDateCalculator.julianDate(from: Date(timeIntervalSince1970: .infinity)))
        XCTAssertThrowsError(try JulianDateCalculator.date(fromJulianDate: .nan))
        XCTAssertThrowsError(try JulianDateCalculator.date(fromJulianDate: .greatestFiniteMagnitude))
        XCTAssertThrowsError(try JulianDateCalculator.modifiedJulianDate(from: .infinity))
        XCTAssertThrowsError(try JulianDateCalculator.julianCenturiesSinceJ2000(julianDate: .nan))
    }
}
