import Foundation
import simd

enum SkyCoordinateGrid {
    private static func vector(longitude: Double, latitude: Double) -> SIMD4<Float> {
        let l = longitude * .pi / 180, b = latitude * .pi / 180
        return SIMD4(Float(cos(b)*cos(l)), Float(cos(b)*sin(l)), Float(sin(b)), 0)
    }
    private static func segments(_ points: [SIMD4<Float>]) -> [SIMD4<Float>] {
        zip(points, points.dropFirst()).flatMap { [$0.0,$0.1] }
    }
    static let equator = segments(stride(from: 0, through: 360, by: 3).map { vector(longitude: Double($0), latitude: 0) })
    static let ecliptic: [SIMD4<Float>] = {
        let eps = 23.43929111 * Double.pi / 180
        return equator.map { p in SIMD4(p.x, p.y * Float(cos(eps)), p.y * Float(sin(eps)), 0) }
    }()
    static let equatorial: [SIMD4<Float>] = {
        let parallels = stride(from: -60, through: 60, by: 30).flatMap { latitude in
            segments(stride(from: 0, through: 360, by: 3).map { vector(longitude: Double($0), latitude: Double(latitude)) })
        }
        let meridians = stride(from: 0, to: 360, by: 30).flatMap { longitude in
            segments(stride(from: -90, through: 90, by: 3).map { vector(longitude: Double(longitude), latitude: Double($0)) })
        }
        return parallels + meridians
    }()
    // Horizontal ENU azimuth from north; EUS renderer axes.
    static let horizontal: [SIMD4<Float>] = equatorial.map { SIMD4($0.y, $0.z, -$0.x, 0) }
    static let meridian: [SIMD4<Float>] = segments(stride(from: 0, through: 360, by: 3).map {
        let angle = Float($0) * .pi / 180
        return SIMD4(0, sin(angle), -cos(angle), 0)
    })
}
