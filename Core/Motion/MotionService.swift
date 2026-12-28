import CoreMotion
import Foundation
import simd

struct DeviceMotionSample: Sendable {
    /// Core Motion quaternion rotates device axes into the north/west/up reference frame.
    let deviceToReference: simd_quatf
    let timestamp: TimeInterval
    let trueNorth: Bool
    let magneticFieldReliable: Bool
}

@MainActor
protocol MotionServiceProtocol: AnyObject {
    var onSample: ((DeviceMotionSample) -> Void)? { get set }
    var onUnavailable: (() -> Void)? { get set }
    func start(preferTrueNorth: Bool)
    func stop()
    func poll()
}

@MainActor
final class MotionService: NSObject, MotionServiceProtocol {
    private let manager = CMMotionManager()
    private var referenceFrame: CMAttitudeReferenceFrame = .xMagneticNorthZVertical
    private var lastTimestamp: TimeInterval?
    private var lastReceived = 0.0
    var onSample: ((DeviceMotionSample) -> Void)?
    var onUnavailable: (() -> Void)?

    func start(preferTrueNorth: Bool) {
        stop()
        let frames = CMMotionManager.availableAttitudeReferenceFrames()
        guard manager.isDeviceMotionAvailable else { onUnavailable?(); return }
        if preferTrueNorth && frames.contains(.xTrueNorthZVertical) { referenceFrame = .xTrueNorthZVertical }
        else if frames.contains(.xMagneticNorthZVertical) { referenceFrame = .xMagneticNorthZVertical }
        else { onUnavailable?(); return }
        beginUpdates()
    }

    private func beginUpdates() {
        manager.deviceMotionUpdateInterval = 1.0 / 60
        manager.showsDeviceMovementDisplay = false
        manager.startDeviceMotionUpdates(using: referenceFrame)
        lastReceived = ProcessInfo.processInfo.systemUptime
    }

    func stop() {
        manager.stopDeviceMotionUpdates()
        lastTimestamp = nil
    }

    func poll() {
        let uptime = ProcessInfo.processInfo.systemUptime
        if let motion = manager.deviceMotion, motion.timestamp != lastTimestamp, abs(uptime - motion.timestamp) < 2 {
            let q = motion.attitude.quaternion
            let vector = SIMD4<Float>(Float(q.x), Float(q.y), Float(q.z), Float(q.w))
            let length = simd_length(vector)
            if length.isFinite && length > 0 {
                lastTimestamp = motion.timestamp
                lastReceived = uptime
                let accuracy = motion.magneticField.accuracy
                onSample?(DeviceMotionSample(deviceToReference: simd_normalize(simd_quatf(vector: vector)), timestamp: motion.timestamp,
                                             trueNorth: referenceFrame == .xTrueNorthZVertical,
                                             magneticFieldReliable: accuracy == .medium || accuracy == .high))
                return
            }
        }
        guard uptime - lastReceived > 3 else { return }
        if referenceFrame == .xTrueNorthZVertical && CMMotionManager.availableAttitudeReferenceFrames().contains(.xMagneticNorthZVertical) {
            stop(); referenceFrame = .xMagneticNorthZVertical; beginUpdates()
        } else { stop(); onUnavailable?() }
    }
}
