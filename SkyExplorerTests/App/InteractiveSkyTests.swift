import XCTest
import simd
import AstronomyEngine
@testable import SkyExplorer

@MainActor
final class InteractiveSkyTests: XCTestCase {
    func testCatalogAndSearch() async throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let repo = LocalStarRepository(url: root.appendingPathComponent("Resources/App/Catalog/stars.json"))
        let stars = try await repo.stars()
        XCTAssertEqual(stars.count, 77)
        let sirius = try await repo.search("sirius")
        XCTAssertEqual(sirius.first?.id, "HIP 32349")
        XCTAssertEqual(try XCTUnwrap(sirius.first?.raDegrees), 101.28708333, accuracy: 1e-7)
        let hip = try await repo.search("32349")
        XCTAssertEqual(hip.first?.id, "HIP 32349")
        let loaded = try await repo.star(id: "HIP 32349")
        XCTAssertEqual(loaded, sirius.first)
    }
    func testProjectionRayAndZoom() async throws {
        var camera = SkyCamera()
        camera.look(at: SIMD3(1, 0, 0))
        XCTAssertEqual(camera.forward.x, 1, accuracy: 1e-5)
        let p = SIMD2<Float>(0.3, -0.5)
        let ray = camera.ray(normalizedPoint: p, aspect: 0.5)
        let projected = try XCTUnwrap(camera.project(direction: ray, aspect: 0.5))
        XCTAssertLessThan(simd_length(projected-p), 1e-5)
        XCTAssertNil(camera.project(direction: -ray, aspect: 0.5))
        camera.zoom(scale: 2, around: p, aspect: 0.5)
        XCTAssertLessThan(simd_length(camera.ray(normalizedPoint:p,aspect:0.5)-ray),1e-5)
        camera.zoom(scale: 10000)
        XCTAssertEqual(camera.verticalFieldOfViewDegrees, 5)
        camera.zoom(scale: 0.0001)
        XCTAssertEqual(camera.verticalFieldOfViewDegrees, 110)
    }
    func testObserverTransformAndSelection() async throws {
        let star = Star(id: "test", name: "Test", hip: nil, raDegrees: 101.28708333, decDegrees: -16.71611111, magnitude: -1.46, spectralType: "A", constellation: "CMa")
        let container = DIContainer(configuration: .test, preferencesRepository: MemoryPreferencesRepository(), starRepository: MockStarRepository(values: [star]), now: { Date(timeIntervalSince1970: 946728000) })
        let model = container.skyMapViewModel
        await model.loadCatalog()
        let observed = try XCTUnwrap(model.observation(for: star))
        let vertex = try XCTUnwrap(model.renderInput.catalog?.vertices.first).positionAndMagnitude
        let direction = model.renderInput.equatorialToWorld * SIMD3(vertex.x, vertex.y, vertex.z)
        XCTAssertLessThan(simd_length(direction - SIMD3(Float(observed.direction.x),Float(observed.direction.z),-Float(observed.direction.y))), 1e-5)
        model.find(star)
        if !observed.isAboveHorizon {
            XCTAssertEqual(model.pendingBelowHorizonStar?.id, star.id)
            model.revealPendingStar()
        }
        XCTAssertEqual(model.selectedStar?.id, star.id)
        var camera = SkyCamera(); camera.look(at: direction)
        let selected = StarSelectionEngine.select(input: model.renderInput, camera: camera, point: .zero, size: SIMD2(400,800))
        XCTAssertEqual(selected, star.id)
        camera.look(at: -direction)
        XCTAssertNil(StarSelectionEngine.select(input: model.renderInput, camera: camera, point: .zero, size: SIMD2(400,800)))
        try model.setManualLocation(latitude: -33.86, longitude: 151.2)
        XCTAssertNotEqual(model.observation(for: star)?.altitudeDegrees, observed.altitudeDegrees)
    }

    func testShaderLayoutAndMagnitudeFiltering() async throws {
        XCTAssertEqual(MemoryLayout<StarVertex>.stride, 32)
        XCTAssertEqual(MemoryLayout<SkyUniforms>.stride, 160)
        let star = Star(id: "faint", name: nil, hip: nil, raDegrees: 0, decDegrees: 90, magnitude: 5, spectralType: nil, constellation: "UMi")
        var input = SkyRenderInput()
        input.catalog = SkyRenderCatalog(stars: [star])
        input.showsBelow = true
        var camera = SkyCamera()
        camera.look(at: SIMD3(0,0,1))
        XCTAssertNil(StarSelectionEngine.select(input: input, camera: camera, point: .zero, size: SIMD2(400,800)))
        input.selectedStarID = star.id
        XCTAssertEqual(StarSelectionEngine.select(input: input, camera: camera, point: .zero, size: SIMD2(400,800)), star.id)
    }

    func testSearchViewModelAndObservationTime() async throws {
        let star = Star(id: "HIP 32349", name: "Sirius", hip: 32349, raDegrees: 101.28708333, decDegrees: -16.71611111, magnitude: -1.46, spectralType: "A", constellation: "CMa")
        let repository = MockStarRepository(values: [star])
        let search = StarSearchViewModel(repository: repository)
        search.query = "SIR"
        await search.search()
        XCTAssertEqual(search.results, [star])
        search.query = "unknown"
        await search.search()
        XCTAssertTrue(search.results.isEmpty)
        var date = Date(timeIntervalSince1970: 946728000)
        let container = DIContainer(configuration: .test, preferencesRepository: MemoryPreferencesRepository(), starRepository: repository, now: { date })
        let model = container.skyMapViewModel
        await model.loadCatalog()
        model.find(star, revealBelow: true)
        let initial = try XCTUnwrap(model.selectedObservation)
        date = date.addingTimeInterval(3600)
        model.refreshTime()
        XCTAssertNotEqual(model.selectedObservation?.altitudeDegrees, initial.altitudeDegrees)
        XCTAssertEqual(model.selectedStar?.displayName, "Sirius")
    }

    func testCatalogHitTestingThroughput() async throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let repo = LocalStarRepository(url: root.appendingPathComponent("Resources/App/Catalog/stars.json"))
        let container = DIContainer(configuration: .test, preferencesRepository: MemoryPreferencesRepository(), starRepository: repo, now: { Date(timeIntervalSince1970: 946728000) })
        let model = container.skyMapViewModel
        await model.loadCatalog()
        let loaded = try await repo.star(id: "HIP 32349")
        let target = try XCTUnwrap(loaded)
        model.find(target, revealBelow: true)
        var camera = SkyCamera()
        camera.look(at: try XCTUnwrap(model.renderInput.focus).direction)
        let input = model.renderInput
        let start = ContinuousClock.now
        var matches = 0
        for _ in 0..<1000 {
            if StarSelectionEngine.select(input: input, camera: camera, point: .zero, size: SIMD2(400,800)) == target.id { matches += 1 }
        }
        let elapsed = start.duration(to: .now)
        XCTAssertEqual(matches, 1000)
        print("SKY_HIT_TEST_1000_DURATION", elapsed)
    }
}
