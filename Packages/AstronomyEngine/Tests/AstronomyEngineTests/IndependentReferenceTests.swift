import Foundation
import XCTest
import simd
import AstronomyEngine

final class IndependentReferenceTests: XCTestCase {
    private struct Fixture: Decodable {
        struct Star: Decodable {
            let name: String
            let rightAscensionHours: Double
            let declinationDegrees: Double
        }

        struct Observer: Decodable {
            let name: String
            let latitudeDegrees: Double
            let longitudeDegrees: Double
        }

        struct Instant: Decodable {
            let utc: String
            let unixSeconds: Double
            let julianDate: Double
            let gmstDegrees: Double
            let precessionRows: [[Double]]
        }

        struct Case: Decodable {
            let dateIndex: Int
            let observerIndex: Int
            let starIndex: Int
            let altitudeDegrees: Double
            let azimuthDegrees: Double
            let hourAngleDegrees: Double
            let direction: [Double]
        }

        let referenceImplementation: String
        let stars: [Star]
        let observers: [Observer]
        let dates: [Instant]
        let cases: [Case]
    }

    private func fixture() throws -> Fixture {
        let bundle = Bundle.module
        let url = try XCTUnwrap(bundle.url(forResource: "stellar-reference", withExtension: "json"))
        return try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
    }

    func testERFAReferenceAcrossObserversStarsAndDateRange() throws {
        let fixture = try fixture()
        XCTAssertEqual(Set(fixture.stars.map(\.name)), ["Sirius", "Polaris", "Vega", "Betelgeuse", "Rigel", "Antares", "Canopus"])
        XCTAssertEqual(fixture.observers.count, 5)
        XCTAssertEqual(fixture.dates.count, 7)
        XCTAssertEqual(fixture.cases.count, 245)

        let engine = AstronomyEngine()
        let coordinates = try fixture.stars.map {
            try EquatorialCoordinate(rightAscensionHours: $0.rightAscensionHours, declinationDegrees: $0.declinationDegrees)
        }

        var maximumDirectionError = 0.0
        var maximumAltitudeError = 0.0
        var maximumAzimuthError = 0.0
        var maximumHourAngleError = 0.0
        var maximumSiderealError = 0.0
        var maximumMatrixError = 0.0
        var worstCase = ""

        for (dateIndex, instant) in fixture.dates.enumerated() {
            let date = Date(timeIntervalSince1970: instant.unixSeconds)
            XCTAssertEqual(try JulianDateCalculator.julianDate(from: date), instant.julianDate, accuracy: 1e-9)
            let gmst = try SiderealTimeCalculator.greenwichMeanSiderealTime(julianDate: instant.julianDate)
            maximumSiderealError = max(maximumSiderealError, abs(signedDifference(gmst.degrees, instant.gmstDegrees)))
            let matrix = try PrecessionCalculator.fromJ2000(julianDate: instant.julianDate)
            for row in 0..<3 {
                for column in 0..<3 {
                    maximumMatrixError = max(maximumMatrixError, abs(matrix[column, row] - instant.precessionRows[row][column]))
                }
            }

            for (observerIndex, observer) in fixture.observers.enumerated() {
                let context = try engine.makeObservationContext(
                    observer: ObserverLocation(latitudeDegrees: observer.latitudeDegrees, longitudeDegrees: observer.longitudeDegrees),
                    date: date
                )
                let results = try engine.observe(coordinates: coordinates, context: context)
                let referenceCases = fixture.cases.filter { $0.dateIndex == dateIndex && $0.observerIndex == observerIndex }
                XCTAssertEqual(Set(referenceCases.map(\.starIndex)), Set(coordinates.indices))
                for testCase in referenceCases {
                    let observed = results[testCase.starIndex]
                    let expected = SIMD3(testCase.direction[0], testCase.direction[1], testCase.direction[2])
                    // The metric uses raw vector operations, independently of AngularDistanceCalculator.
                    let cross = simd_cross(observed.direction, expected)
                    let error = atan2(hypot(hypot(cross.x, cross.y), cross.z), simd_dot(observed.direction, expected)) * (180 / .pi)
                    if error > maximumDirectionError {
                        maximumDirectionError = error
                        worstCase = "\(fixture.stars[testCase.starIndex].name), \(observer.name), \(instant.utc)"
                    }
                    maximumAltitudeError = max(maximumAltitudeError, abs(observed.altitudeDegrees - testCase.altitudeDegrees))
                    maximumAzimuthError = max(maximumAzimuthError, abs(signedDifference(try XCTUnwrap(observed.azimuthDegrees), testCase.azimuthDegrees)))
                    maximumHourAngleError = max(maximumHourAngleError, abs(signedDifference(try XCTUnwrap(observed.hourAngleDegrees), testCase.hourAngleDegrees)))
                    XCTAssertLessThan(error, 0.00001, worstCase)
                }
            }
        }

        XCTAssertLessThan(maximumSiderealError, 0.00001)
        XCTAssertLessThan(maximumMatrixError, 1e-12)
        XCTAssertLessThan(maximumAltitudeError, 0.00001)
        XCTAssertLessThan(maximumAzimuthError, 0.00001)
        XCTAssertLessThan(maximumHourAngleError, 0.00001)
        print("ERFA_VALIDATION cases=\(fixture.cases.count) max_direction_deg=\(maximumDirectionError) max_altitude_deg=\(maximumAltitudeError) max_azimuth_deg=\(maximumAzimuthError) max_hour_angle_deg=\(maximumHourAngleError) max_gmst_deg=\(maximumSiderealError) max_matrix_component=\(maximumMatrixError) worst_case=\(worstCase)")
    }

    private func signedDifference(_ first: Double, _ second: Double) -> Double {
        let difference = first - second
        return atan2(sin(difference * .pi / 180), cos(difference * .pi / 180)) * 180 / .pi
    }
}
