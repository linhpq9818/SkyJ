import simd

enum ConstellationSelectionService {
    static func select(input: SkyRenderInput, camera: SkyCamera, point: SIMD2<Float>, size: SIMD2<Float>) -> ConstellationID? {
        guard input.showsConstellations, let catalog = input.catalog, size.x > 0, size.y > 0 else { return nil }
        var closest: ConstellationID?
        var tolerance: Float = 14
        let aspect = size.x / size.y
        for item in catalog.constellations.objects {
            for i in stride(from: item.range.lowerBound, to: item.range.upperBound, by: 2) {
                guard let (a, b) = ConstellationRenderer.project(catalog.constellationVertices[i], catalog.constellationVertices[i + 1], input: input, camera: camera, aspect: aspect) else { continue }
                let p = (a - point) * size / 2, q = (b - point) * size / 2
                let line = q - p
                let t = simd_length_squared(line) > 0 ? max(0, min(1, -simd_dot(p, line) / simd_length_squared(line))) : 0
                let distance = simd_length(p + t * line)
                if distance < tolerance { tolerance = distance; closest = item.definition.id }
            }
        }
        return closest
    }
}
