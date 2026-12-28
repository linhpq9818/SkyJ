import simd

enum StarSelectionEngine {
    static func select(input: SkyRenderInput, camera: SkyCamera, point: SIMD2<Float>, size: SIMD2<Float>, tolerance: Float = 24) -> String? {
        guard let catalog = input.catalog, size.x > 0, size.y > 0 else { return nil }
        let aspect = size.x / size.y
        let ray = camera.ray(normalizedPoint: point, aspect: aspect)
        let equatorialRay = simd_transpose(input.equatorialToWorld) * ray
        // The unnormalized ray delta in the perspective plane bounds the chord distance of normalized rays.
        let radius = 2 * tolerance * camera.tangentHalfFOV / size.y + 0.0001
        let count = input.visibleVertexCount(camera: camera)
        let upperLimit = input.stellarMagnitudeLimit(camera: camera)
        var nearest: String?
        var distance = tolerance
        catalog.spatialIndex.forEachCandidate(center: equatorialRay, chordRadius: radius) { index in
            guard input.isVisible(index: index, count: count) else { return }
            let v = catalog.vertices[index].positionAndMagnitude
            let d = input.equatorialToWorld * SIMD3(v.x, v.y, v.z)
            guard d.y < 0 || v.w <= upperLimit || index == input.selectedIndex ||
                    (input.showsConstellations && catalog.constellations.endpointIndices.contains(index)) else { return }
            guard simd_dot(ray, d) > 0, input.showsBelow || d.y >= 0,
                  let projected = camera.project(direction: d, aspect: aspect) else { return }
            let delta = simd_length((projected - point) * size / 2)
            if delta < distance { distance = delta; nearest = catalog.stars[index].id }
        }
        return nearest
    }
}
