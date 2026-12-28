import UIKit
import simd

struct DeviceOrientationService {
    /// NWU reference -> renderer EUS. The renderer's -Z points north; +Y is up.
    private static let referenceToWorld = simd_quatf(simd_float3x3(columns: (
        SIMD3<Float>(0, 0, -1), SIMD3<Float>(-1, 0, 0), SIMD3<Float>(0, 1, 0)
    )))

    static func cameraOrientation(sample: DeviceMotionSample, interfaceOrientation: UIInterfaceOrientation,
                                  offsetDegrees: Double) -> simd_quatf {
        // Camera forward (-Z) is the rear-facing direction of the physical device.
        let roll: Float = switch interfaceOrientation {
        case .landscapeLeft: -.pi / 2
        case .landscapeRight: .pi / 2
        case .portraitUpsideDown: .pi
        default: 0
        }
        let screenToDevice = simd_quatf(angle: roll, axis: SIMD3(0, 0, 1))
        let headingCorrection = simd_quatf(angle: -Float(offsetDegrees) * .pi / 180, axis: SIMD3(0, 1, 0))
        return simd_normalize(headingCorrection * referenceToWorld * sample.deviceToReference * screenToDevice)
    }
}
