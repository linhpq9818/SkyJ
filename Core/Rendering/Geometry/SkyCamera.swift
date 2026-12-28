import Foundation
import simd
import AstronomyEngine

public struct SkyCamera: Sendable {
    public private(set) var orientation: simd_quatf
    public private(set) var verticalFieldOfViewDegrees: Float
    public static let minimumFieldOfView: Float = 5
    public static let maximumFieldOfView: Float = 110
    var appliesRefraction = false
    var flipHorizontal = false
    var flipVertical = false
    var projectionSigns: SIMD2<Float> { SIMD2(flipHorizontal ? -1 : 1, flipVertical ? -1 : 1) }
    var projectionBasis: simd_float3x3 {
        var matrix = simd_float3x3(orientation)
        matrix.columns.0 *= projectionSigns.x; matrix.columns.1 *= projectionSigns.y
        return matrix
    }
    private var highMagnification = false
    private var activeMinimumFOV: Float { highMagnification ? 0.025 : Self.minimumFieldOfView }

    public init(azimuthDegrees: Float = 180, altitudeDegrees: Float = 35, fieldOfViewDegrees: Float = 65) {
        orientation = Self.orientation(azimuthDegrees: azimuthDegrees, altitudeDegrees: altitudeDegrees)
        verticalFieldOfViewDegrees = min(Self.maximumFieldOfView, max(Self.minimumFieldOfView, fieldOfViewDegrees))
    }

    public var forward: SIMD3<Float> { orientation.act(SIMD3(0, 0, -1)) }
    public var right: SIMD3<Float> { orientation.act(SIMD3(1, 0, 0)) }

    public static func orientation(azimuthDegrees: Float, altitudeDegrees: Float) -> simd_quatf {
        let yaw = simd_quatf(angle: -azimuthDegrees * .pi / 180, axis: SIMD3(0, 1, 0))
        let pitch = simd_quatf(angle: altitudeDegrees * .pi / 180, axis: SIMD3(1, 0, 0))
        return simd_normalize(yaw * pitch)
    }

    public mutating func look(at direction: SIMD3<Float>) {
        let direction = apparentDirection(direction)
        guard let horizontal = try? CoordinateConverter.horizontalCoordinate(from: SIMD3<Double>(Double(direction.x), -Double(direction.z), Double(direction.y))) else { return }
        orientation = Self.orientation(
            azimuthDegrees: Float(horizontal.azimuthDegrees ?? 0),
            altitudeDegrees: Float(horizontal.altitudeDegrees)
        )
    }

    public mutating func setOrientation(_ orientation: simd_quatf) {
        self.orientation = simd_normalize(orientation)
    }

    /// Incremental camera-local drag preserves a continuous quaternion at zenith.
    public mutating func pan(horizontalRadians: Float, verticalRadians: Float) {
        let yaw = simd_quatf(angle: horizontalRadians, axis: SIMD3(0, 1, 0))
        let pitch = simd_quatf(angle: verticalRadians, axis: SIMD3(1, 0, 0))
        orientation = simd_normalize(orientation * yaw * pitch)
    }

    public mutating func zoom(scale: Float) {
        guard scale.isFinite, scale > 0 else { return }
        let tangent = tan(verticalFieldOfViewDegrees * .pi / 360) / scale
        let degrees = 2 * atan(tangent) * 180 / .pi
        verticalFieldOfViewDegrees = min(Self.maximumFieldOfView, max(activeMinimumFOV, degrees))
    }

    public mutating func zoom(scale: Float, around point: SIMD2<Float>, aspect: Float) {
        let before = ray(normalizedPoint: point, aspect: aspect)
        zoom(scale: scale)
        let after = ray(normalizedPoint: point, aspect: aspect)
        setOrientation(simd_quatf(from: after, to: before) * orientation)
    }
    mutating func setSolarMagnification(_ enabled: Bool) {
        highMagnification = enabled
        setFieldOfView(verticalFieldOfViewDegrees)
    }
    mutating func setFieldOfView(_ degrees: Float) {
        verticalFieldOfViewDegrees = min(Self.maximumFieldOfView, max(activeMinimumFOV, degrees))
    }

    mutating func fit(angularRadiusDegrees: Float, aspect: Float) {
        let radius = min(53, max(3, angularRadiusDegrees * 1.15)) * .pi / 180
        let degrees = 2 * atan(tan(radius) / min(1, max(0.1, aspect))) * 180 / .pi
        setFieldOfView(degrees)
    }
    public mutating func resetZoom() { verticalFieldOfViewDegrees = 65 }
    public var tangentHalfFOV: Float { tan(verticalFieldOfViewDegrees * .pi / 360) }

    /// Perspective normalized device coordinates (X right, Y up).
    public func project(direction: SIMD3<Float>, aspect: Float) -> SIMD2<Float>? {
        guard aspect.isFinite, aspect > 0 else { return nil }
        let local = orientation.inverse.act(apparentDirection(direction))
        let depth = -local.z
        guard depth > 0.0001 else { return nil }
        let projected = projectionSigns * SIMD2(local.x / (depth * tangentHalfFOV * aspect), local.y / (depth * tangentHalfFOV))
        guard abs(projected.x) <= 1, abs(projected.y) <= 1 else { return nil }
        return projected
    }

    func apparentDirection(_ direction: SIMD3<Float>) -> SIMD3<Float> {
        guard appliesRefraction, simd_length(direction) > 0 else { return direction }
        let unit = simd_normalize(direction)
        let altitude = Double(asin(max(-1,min(1,unit.y)))*180 / .pi)
        guard let apparent = AtmosphericRefraction.apparentAltitude(geometric: altitude), abs(unit.y) < 0.999999 else { return direction }
        return withAltitude(direction, degrees: apparent)
    }
    func geometricDirection(_ direction: SIMD3<Float>) -> SIMD3<Float> {
        guard appliesRefraction, simd_length(direction) > 0 else { return direction }
        let observed = Double(asin(max(-1,min(1,simd_normalize(direction).y)))*180 / .pi)
        guard observed >= -0.36, observed < 89.9 else { return direction }
        var geometric = observed
        for _ in 0..<5 {
            guard let corrected = AtmosphericRefraction.apparentAltitude(geometric: geometric) else { return direction }
            geometric += observed-corrected
        }
        return withAltitude(direction,degrees:geometric)
    }
    private func withAltitude(_ direction: SIMD3<Float>, degrees: Double) -> SIMD3<Float> {
        let planar = SIMD2(direction.x,direction.z)
        guard simd_length(planar) > 0.000001 else { return direction }
        let unit = simd_normalize(planar)
        let radians = Float(degrees * .pi/180), length = simd_length(direction)
        return SIMD3(unit.x*cos(radians),sin(radians),unit.y*cos(radians))*length
    }

    public func ray(normalizedPoint: SIMD2<Float>, aspect: Float) -> SIMD3<Float> {
        let local = SIMD3(normalizedPoint.x * projectionSigns.x * tangentHalfFOV * aspect, normalizedPoint.y * projectionSigns.y * tangentHalfFOV, -1)
        return geometricDirection(orientation.act(simd_normalize(local)))
    }
}

/// Retained across navigation, independent of SwiftUI observation and frame updates.
@MainActor
final class SkyCameraSession {
    var camera = SkyCamera()
    let resources = SkyMetalResources()
    let constellationMembership: ConstellationMembership?
    var isTracking = false
    var focusID: UUID?
    var resetID: UUID?

    init(membership: ConstellationMembership? = nil) {
        self.constellationMembership = membership
    }
}
