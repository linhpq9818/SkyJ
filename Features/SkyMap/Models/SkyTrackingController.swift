import Foundation
import Observation
import UIKit
import simd
import AstronomyEngine

enum TrackingStatus: Equatable {
    case manual, acquiring, trueNorth, correctedMagnetic, magnetic, unreliable, unavailable
}

struct SkyPointing: Equatable {
    let azimuth: Double?
    let altitude: Double
}

@MainActor
@Observable
final class SkyTrackingController {
    private let motion: (any MotionServiceProtocol)?
    private let location: (any LocationServiceProtocol)?
    private let session: SkyCameraSession
    private(set) var enabled = false
    private(set) var status: TrackingStatus = .manual
    private(set) var pointing: SkyPointing?
    @ObservationIgnored private var onFrameDemandChanged: (() -> Void)?
    @ObservationIgnored private var frameConsumerID: UUID?
    var requiresMotionFrames: Bool { running }
    @ObservationIgnored private var visible = false
    @ObservationIgnored private var foreground = false
    @ObservationIgnored private var running = false
    @ObservationIgnored private var orientation: UIInterfaceOrientation = .portrait
    @ObservationIgnored private var lastTimestamp: TimeInterval?
    @ObservationIgnored private var lastInfoTimestamp: TimeInterval = 0
    @ObservationIgnored private var lastDeclination: Double?
    @ObservationIgnored private var declinationTimestamp: TimeInterval = 0
    @ObservationIgnored private var preferTrueNorth = false
    @ObservationIgnored var headingOffset = 0.0
    @ObservationIgnored var showsPointing = true

    init(session: SkyCameraSession, motion: (any MotionServiceProtocol)?, location: (any LocationServiceProtocol)?) {
        self.session = session
        self.motion = motion
        self.location = location
        motion?.onSample = { [weak self] sample in self?.receive(sample) }
        motion?.onUnavailable = { [weak self] in self?.unavailable() }
    }

    func toggle() { enabled ? disable() : enable() }

    func enable() {
        guard motion != nil else { unavailable(); return }
        enabled = true
        session.isTracking = true
        status = .acquiring
        updateLifecycle()
        onFrameDemandChanged?()
    }

    func disable() {
        enabled = false
        session.isTracking = false
        status = .manual
        pointing = nil
        stop()
        onFrameDemandChanged?()
    }

    func attachFrameConsumer(id: UUID, onChange: @escaping () -> Void) {
        frameConsumerID = id
        onFrameDemandChanged = onChange
        updateLifecycle()
    }

    func detachFrameConsumer(id: UUID) {
        guard frameConsumerID == id else { return }
        frameConsumerID = nil
        onFrameDemandChanged = nil
        updateLifecycle()
    }

    func consumeMotionFrame() { if running { motion?.poll() } }

    func setVisible(_ value: Bool) { visible = value; updateLifecycle() }
    func setForeground(_ value: Bool) { foreground = value; updateLifecycle() }
    func setInterfaceOrientation(_ value: UIInterfaceOrientation) { if value != .unknown { orientation = value } }

    private func updateLifecycle() {
        guard enabled, visible, foreground, frameConsumerID != nil else { stop(); return }
        guard !running else { return }
        running = true
        status = .acquiring
        location?.startHeading()
        preferTrueNorth = location?.canUseTrueNorth == true
        motion?.start(preferTrueNorth: preferTrueNorth)
        onFrameDemandChanged?()
    }

    private func stop() {
        guard running else { return }
        running = false
        motion?.stop()
        location?.stopHeading()
        lastTimestamp = nil
        lastInfoTimestamp = 0
        lastDeclination = nil
        preferTrueNorth = false
        onFrameDemandChanged?()
    }

    func refreshReferenceFrame() {
        guard running, !preferTrueNorth, location?.canUseTrueNorth == true else { return }
        preferTrueNorth = true
        lastTimestamp = nil
        status = .acquiring
        motion?.start(preferTrueNorth: true)
        onFrameDemandChanged?()
    }

    private func unavailable() {
        disable()
        status = .unavailable
    }

    private func receive(_ sample: DeviceMotionSample) {
        guard running, enabled else { return }
        if let declination = location?.magneticDeclination {
            lastDeclination = declination
            declinationTimestamp = sample.timestamp
        } else if sample.timestamp - declinationTimestamp > 60 { lastDeclination = nil }
        let correction = sample.trueNorth ? 0 : (lastDeclination ?? 0)
        let nextStatus: TrackingStatus
        if !sample.magneticFieldReliable { nextStatus = .unreliable }
        else if sample.trueNorth { nextStatus = .trueNorth }
        else if lastDeclination != nil { nextStatus = .correctedMagnetic }
        else { nextStatus = .magnetic }
        if status != nextStatus { status = nextStatus }

        var target = DeviceOrientationService.cameraOrientation(sample: sample, interfaceOrientation: orientation,
                                                                 offsetDegrees: correction + headingOffset)
        let current = session.camera.orientation
        if simd_dot(current.vector, target.vector) < 0 { target = simd_quatf(vector: -target.vector) }
        let dt = min(0.1, max(0.001, sample.timestamp - (lastTimestamp ?? (sample.timestamp - 1.0 / 60))))
        lastTimestamp = sample.timestamp
        // SLERP follows the shortest arc. Exponential smoothing is independent of sensor frequency.
        let alpha = Float(1 - exp(-dt / 0.065))
        session.camera.setOrientation(simd_slerp(current, target, alpha))

        if showsPointing && sample.timestamp - lastInfoTimestamp >= 0.2 {
            lastInfoTimestamp = sample.timestamp
            let forward = session.camera.forward
            if let horizontal = try? CoordinateConverter.horizontalCoordinate(from: SIMD3<Double>(Double(forward.x), -Double(forward.z), Double(forward.y))) {
                pointing = SkyPointing(azimuth: horizontal.azimuthDegrees, altitude: horizontal.altitudeDegrees)
            }
        } else if !showsPointing && pointing != nil { pointing = nil }
    }
}
