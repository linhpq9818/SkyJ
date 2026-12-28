import Foundation
import XCTest
import simd
import AstronomyEngine

final class CoordinateConversionTests: XCTestCase {
    private let engine = AstronomyEngine()
    private let j2000Date = Date(timeIntervalSince1970: 946_728_000)

    private func context(
        latitude: Double, longitude: Double, date: Date? = nil
    ) throws -> ObservationContext {
        try engine.makeObservationContext(
            observer: ObserverLocation(latitudeDegrees: latitude, longitudeDegrees: longitude),
            date: date ?? j2000Date
        )
    }

    private func observe(raOffsetHours: Double, declination: Double, in context: ObservationContext) throws -> ObservationResult {
        try engine.observe(
            coordinate: EquatorialCoordinate(
                rightAscensionHours: context.localMeanSiderealTime.hours + raOffsetHours,
                declinationDegrees: declination,
                frame: context.meanFrame
            ),
            context: context
        )
    }

    func testEquatorialObserverZenithNadirAndCardinalHorizon() throws {
        let context = try context(latitude: 0, longitude: 0)
        let zenith = try observe(raOffsetHours: 0, declination: 0, in: context)
        XCTAssertEqual(zenith.altitudeDegrees, 90, accuracy: 1e-12)
        XCTAssertNil(zenith.azimuthDegrees)
        XCTAssertTrue(zenith.isAboveHorizon)
        XCTAssertEqual(try XCTUnwrap(zenith.hourAngleHours), 0, accuracy: 1e-12)

        let nadir = try observe(raOffsetHours: 12, declination: 0, in: context)
        XCTAssertEqual(nadir.altitudeDegrees, -90, accuracy: 1e-12)
        XCTAssertNil(nadir.azimuthDegrees)
        XCTAssertFalse(nadir.isAboveHorizon)

        let east = try observe(raOffsetHours: 6, declination: 0, in: context)
        XCTAssertEqual(east.altitudeDegrees, 0)
        XCTAssertEqual(try XCTUnwrap(east.azimuthDegrees), 90, accuracy: 1e-12)
        XCTAssertTrue(east.isAboveHorizon)
        XCTAssertEqual(try XCTUnwrap(east.hourAngleHours), -6, accuracy: 1e-12)

        let west = try observe(raOffsetHours: -6, declination: 0, in: context)
        XCTAssertEqual(west.altitudeDegrees, 0)
        XCTAssertEqual(try XCTUnwrap(west.azimuthDegrees), 270, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(west.hourAngleHours), 6, accuracy: 1e-12)
    }

    func testCelestialPolesInBothHemispheres() throws {
        let northPole = try EquatorialCoordinate(rightAscensionHours: 0, declinationDegrees: 90)
        let southPole = try EquatorialCoordinate(rightAscensionHours: 0, declinationDegrees: -90)
        let north = try context(latitude: 45, longitude: 106)
        let south = try context(latitude: -34, longitude: 151)

        let northPosition = try engine.observe(coordinate: northPole, context: north)
        let southPosition = try engine.observe(coordinate: northPole, context: south)
        XCTAssertEqual(northPosition.altitudeDegrees, 45, accuracy: 1e-12)
        XCTAssertEqual(southPosition.altitudeDegrees, -34, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(northPosition.azimuthDegrees), 0, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(southPosition.azimuthDegrees), 0, accuracy: 1e-12)
        XCTAssertNil(northPosition.hourAngle)
        XCTAssertTrue(northPosition.isAboveHorizon)
        XCTAssertFalse(southPosition.isAboveHorizon)

        let southernPole = try engine.observe(coordinate: southPole, context: south)
        XCTAssertEqual(southernPole.altitudeDegrees, 34, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(southernPole.azimuthDegrees), 180, accuracy: 1e-12)
    }

    func testGeographicPolesAndMeridianCrossing() throws {
        let northern = try context(latitude: 90, longitude: 25)
        let southern = try context(latitude: -90, longitude: -120)
        let north = try observe(raOffsetHours: 0, declination: 45, in: northern)
        let south = try observe(raOffsetHours: 0, declination: 45, in: southern)
        XCTAssertEqual(north.altitudeDegrees, 45, accuracy: 1e-12)
        XCTAssertEqual(south.altitudeDegrees, -45, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(north.azimuthDegrees), 180, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(south.azimuthDegrees), 0, accuracy: 1e-12)

        let midLatitude = try context(latitude: 30, longitude: -45)
        let transit = try observe(raOffsetHours: 0, declination: 0, in: midLatitude)
        XCTAssertEqual(transit.altitudeDegrees, 60, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(transit.azimuthDegrees), 180, accuracy: 1e-12)
    }

    func testCircumpolarLowerTransit() throws {
        let northern = try context(latitude: 50, longitude: 0)
        let southern = try context(latitude: -50, longitude: 180)
        let north = try observe(raOffsetHours: 12, declination: 75, in: northern)
        let south = try observe(raOffsetHours: 12, declination: -75, in: southern)
        XCTAssertEqual(north.altitudeDegrees, 35, accuracy: 1e-12)
        XCTAssertEqual(south.altitudeDegrees, 35, accuracy: 1e-12)
        XCTAssertTrue(north.isAboveHorizon)
        XCTAssertTrue(south.isAboveHorizon)
    }

    func testEquatorialToHorizontalRoundTrip() throws {
        for (latitude, longitude) in [(21.0285, 105.8542), (-33.8688, 151.2093), (90, 25), (-90, -10), (0, 465)] {
            let context = try context(latitude: latitude, longitude: longitude, date: Date(timeIntervalSince1970: 1_767_225_600))
            for (ra, dec) in [(23.9999, 89.99), (0.0001, -89.99), (6.75, -16.7), (5, 90), (12, -90)] {
                let coordinate = try EquatorialCoordinate(rightAscensionHours: ra, declinationDegrees: dec)
                let observed = try engine.observe(coordinate: coordinate, context: context)
                let restored = try engine.equatorialCoordinate(from: observed.horizontal, context: context)
                XCTAssertEqual(restored.frame, .fk5J2000)
                XCTAssertLessThan(try AngularDistanceCalculator.betweenEquatorial(coordinate, restored).degrees, 1e-10)
                XCTAssertEqual(simd_length(observed.direction), 1, accuracy: 1e-12)
            }
        }
    }

    func testHorizontalToEquatorialRoundTripNearSingularities() throws {
        let context = try context(latitude: 10.8231, longitude: 106.6297, date: Date(timeIntervalSince1970: 2_214_086_400))
        let positions: [(Double, Double?)] = [
            (90, nil), (-90, nil), (89.9999, 359.9), (-89.9999, 17),
            (0, 90), (0.00000001, 0), (-0.00000001, 180), (45, 270)
        ]
        for (altitude, azimuth) in positions {
            let horizontal = try HorizontalCoordinate(altitudeDegrees: altitude, azimuthDegrees: azimuth)
            let equatorial = try engine.equatorialCoordinate(from: horizontal, context: context, frame: context.meanFrame)
            let result = try engine.observe(coordinate: equatorial, context: context)
            XCTAssertEqual(equatorial.frame, context.meanFrame)
            XCTAssertLessThan(AngularDistanceCalculator.betweenHorizontal(horizontal, result.horizontal).degrees, 1e-10)
            XCTAssertEqual(result.isAboveHorizon, horizontal.isAboveHorizon)
            if abs(altitude) == 90 { XCTAssertNil(result.azimuthDegrees) }
        }
    }

    func testContextTransformAndPrecessionAppliedOnlyOnce() throws {
        let context = try context(latitude: 51.4779, longitude: 0, date: Date(timeIntervalSince1970: 4_133_894_400))
        let star = try EquatorialCoordinate(rightAscensionHours: 18.6156, declinationDegrees: 38.7836)
        let precessed = try PrecessionCalculator.coordinate(star, in: context.meanFrame)
        let earlierFrame = EquatorialFrame.fk5MeanEquatorAndEquinox(julianDate: 2_433_282.5)
        let earlier = try PrecessionCalculator.coordinate(star, in: earlierFrame)
        let all = try engine.observe(coordinates: [star, precessed, earlier], context: context)
        let observed = try XCTUnwrap(all.first)
        let matrixDirection = context.equatorialToLocalTransform * CoordinateConverter.equatorialVector(star)
        XCTAssertLessThan(try AngularDistanceCalculator.betweenVectors(matrixDirection, observed.direction).degrees, 1e-10)
        for result in all {
            XCTAssertLessThan(try AngularDistanceCalculator.betweenVectors(observed.direction, result.direction).degrees, 1e-10)
            XCTAssertEqual(result.equatorialOfDate.frame, context.meanFrame)
        }
        XCTAssertEqual(simd_determinant(context.equatorialToLocalTransform), 1, accuracy: 1e-12)
        XCTAssertTrue(try engine.observe(coordinates: [], context: context).isEmpty)
    }

    func testObservationDateValidation() throws {
        let observer = ObserverLocation.greenwich
        XCTAssertThrowsError(try engine.makeObservationContext(observer: observer, date: Date(timeIntervalSince1970: -2_208_988_801)))
        XCTAssertThrowsError(try engine.makeObservationContext(observer: observer, date: Date(timeIntervalSince1970: 4_133_980_800)))
    }
}
