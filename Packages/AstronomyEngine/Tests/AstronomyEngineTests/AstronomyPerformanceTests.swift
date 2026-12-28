import Foundation
import XCTest
import AstronomyEngine

final class AstronomyPerformanceTests: XCTestCase {
    func testBulkConversion1000() throws {
        try benchmark(count: 1_000)
    }

    func testBulkConversion10000() throws {
        try benchmark(count: 10_000)
    }

    func testBulkConversion100000() throws {
        try benchmark(count: 100_000)
    }

    private func benchmark(count: Int) throws {
        let engine = AstronomyEngine()
        let context = try engine.makeObservationContext(
            observer: ObserverLocation(latitudeDegrees: 21.0285, longitudeDegrees: 105.8542),
            date: Date(timeIntervalSince1970: 1_767_225_600)
        )
        // Synthetic uniformly spaced latitude bands and golden-angle longitude.
        // Seeds and input construction are outside the measured transformation.
        let coordinates = try (0..<count).map { index in
            let z = -1 + 2 * (Double(index) + 0.5) / Double(count)
            return try EquatorialCoordinate(
                rightAscensionHours: Double(index) * (137.507764 / 15),
                declinationDegrees: asin(z) * 180 / .pi
            )
        }
        measure {
            do {
                let results = try engine.observe(coordinates: coordinates, context: context)
                XCTAssertEqual(results.count, count)
                XCTAssertTrue(results.last?.direction.z.isFinite ?? false)
            } catch {
                XCTFail("Bulk observation failed: \(error)")
            }
        }
    }
}
