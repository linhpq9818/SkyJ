import XCTest
import AstronomyEngine

final class SiderealTimeTests: XCTestCase {
    func testIndependentGreenwichReferences() throws {
        // Meeus example 12.a: 1987-04-10 00:00 UT, 13h 10m 46.3668s.
        let meeus = (13 + 10.0 / 60 + 46.3668 / 3600) * 15
        XCTAssertEqual(
            try SiderealTimeCalculator.greenwichMeanSiderealTime(julianDate: 2_446_895.5).degrees,
            meeus, accuracy: 1e-6
        )
        // ERFA/SOFA gmst82 validation, JD 2400000.5 + 53736.0.
        let referenceRadians = 1.754174981860675096
        XCTAssertEqual(
            try SiderealTimeCalculator.greenwichMeanSiderealTime(julianDate: 2_453_736.5).radians,
            referenceRadians, accuracy: 1e-8
        )
        XCTAssertEqual(
            try SiderealTimeCalculator.greenwichMeanSiderealTime(julianDate: 2_451_545).degrees,
            280.46061837, accuracy: 1e-10
        )
    }

    func testEastAndWestLongitudeAndWrap() throws {
        let jd = AstronomyConstants.j2000JulianDate
        let east = try SiderealTimeCalculator.localMeanSiderealTime(julianDate: jd, longitudeDegrees: 90)
        let west = try SiderealTimeCalculator.localMeanSiderealTime(julianDate: jd, longitudeDegrees: -90)
        XCTAssertEqual(east.degrees, 10.46061837, accuracy: 1e-10)
        XCTAssertEqual(west.degrees, 190.46061837, accuracy: 1e-10)
        XCTAssertEqual(
            try SiderealTimeCalculator.localMeanSiderealTime(julianDate: jd, longitudeDegrees: 450),
            east
        )
        XCTAssertTrue((0..<24).contains(east.hours))
        XCTAssertTrue((0..<24).contains(west.hours))
    }

    func testSiderealDayTransition() throws {
        let jd = 2_451_545.49999
        let before = try SiderealTimeCalculator.greenwichMeanSiderealTime(julianDate: jd)
        let after = try SiderealTimeCalculator.greenwichMeanSiderealTime(julianDate: jd + 0.00002)
        XCTAssertEqual(after.signedDifference(from: before).degrees, 0.00002 * 360.98564736629, accuracy: 1e-7)

        let nextDay = try SiderealTimeCalculator.greenwichMeanSiderealTime(julianDate: jd + 1)
        XCTAssertEqual(nextDay.signedDifference(from: before).degrees, 0.98564736629, accuracy: 1e-8)
    }

    func testSignedHourAngleAndMeridianCrossing() throws {
        let transit = try Angle(hours: 23.5)
        let centered = try HourAngleCalculator.localHourAngle(localSiderealTime: transit, rightAscensionHours: 23.5)
        XCTAssertEqual(centered.degrees, 0)
        let west = try HourAngleCalculator.localHourAngle(localSiderealTime: try Angle(hours: 0.5), rightAscensionHours: 23.5)
        XCTAssertEqual(west.hours, 1, accuracy: 1e-12)
        XCTAssertEqual(west.radians, .pi / 12, accuracy: 1e-12)
        let east = try HourAngleCalculator.localHourAngle(localSiderealTime: transit, rightAscensionHours: 0.5)
        XCTAssertEqual(east.hours, -1, accuracy: 1e-12)
        let opposite = try HourAngleCalculator.localHourAngle(localSiderealTime: try Angle(hours: 12), rightAscensionHours: 0)
        XCTAssertEqual(opposite.degrees, -180)
    }

    func testInvalidSiderealInputs() throws {
        XCTAssertThrowsError(try SiderealTimeCalculator.greenwichMeanSiderealTime(julianDate: .nan))
        XCTAssertThrowsError(try SiderealTimeCalculator.greenwichMeanSiderealTime(julianDate: 2_400_000))
        XCTAssertThrowsError(try SiderealTimeCalculator.localMeanSiderealTime(julianDate: 2_451_545, longitudeDegrees: .infinity))
        XCTAssertThrowsError(try HourAngleCalculator.localHourAngle(localSiderealTime: Angle(hours: 0), rightAscensionHours: .nan))
    }
}
