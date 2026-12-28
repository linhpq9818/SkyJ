@preconcurrency import AVFoundation
import UIKit
import CoreMedia
import Observation

struct CameraProjection: Sendable {
    let horizontalFOV: Float
    let nativeAspect: Float
    func verticalFOV(viewAspect: Float, portrait: Bool) -> Float {
        let horizontalTangent = tan(horizontalFOV * .pi / 360)
        let verticalTangent = horizontalTangent / nativeAspect
        let imageAspect = portrait ? 1 / nativeAspect : nativeAspect
        let imageVerticalTangent = portrait ? horizontalTangent : verticalTangent
        // Aspect-fill crops the image in one dimension. Scale both projection axes equally.
        let cropped = imageVerticalTangent * min(1, imageAspect / max(0.001, viewAspect))
        return 2 * atan(cropped) * 180 / .pi
    }
}

/// AVCaptureSession supports preview-layer attachment on the main thread and serialized
/// configuration/start/stop on a worker queue. All session mutations are owned by this actor.
private final class CaptureSessionHandle: @unchecked Sendable {
    let session = AVCaptureSession()
}

private actor CameraWorker {
    nonisolated let handle = CaptureSessionHandle()
    private var session: AVCaptureSession { handle.session }
    private var projection: CameraProjection?
    private var desired = false

    func start() throws -> CameraProjection {
        desired = true
        if let projection {
            if !session.isRunning { session.startRunning() }
            return projection
        }
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) else {
            throw CameraFailure.unavailable
        }
        let input = try AVCaptureDeviceInput(device: device)
        session.beginConfiguration()
        if session.canSetSessionPreset(.high) { session.sessionPreset = .high }
        guard session.canAddInput(input) else { session.commitConfiguration(); throw CameraFailure.unavailable }
        session.addInput(input)
        session.commitConfiguration()
        let dimensions = CMVideoFormatDescriptionGetDimensions(device.activeFormat.formatDescription)
        let fov = device.activeFormat.videoFieldOfView
        guard dimensions.width > 0, dimensions.height > 0, fov > 0 else { throw CameraFailure.unavailable }
        let projection = CameraProjection(horizontalFOV: fov, nativeAspect: Float(dimensions.width) / Float(dimensions.height))
        self.projection = projection
        if desired { session.startRunning() }
        guard session.isRunning else { throw CameraFailure.unavailable }
        return projection
    }

    func stop() {
        desired = false
        if session.isRunning { session.stopRunning() }
    }
}

private enum CameraFailure: Error { case unavailable }

@MainActor @Observable
final class SkyCameraCapture {
    enum Status: Equatable { case idle, requesting, running, denied, unavailable }
    @ObservationIgnored private let worker = CameraWorker()
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    private(set) var status = Status.idle
    private(set) var projection: CameraProjection?
    var session: AVCaptureSession { worker.handle.session }

    func run() async {
        let generation = UUID(); self.generation = generation
        status = .requesting
        let authorized: Bool
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: authorized = true
        case .notDetermined: authorized = await AVCaptureDevice.requestAccess(for: .video)
        default: authorized = false
        }
        guard generation == self.generation, !Task.isCancelled else { return }
        guard authorized else { status = .denied; return }
        do {
            let result = try await worker.start()
            guard generation == self.generation, !Task.isCancelled else { return }
            projection = result; status = .running
            observeSession()
        } catch {
            guard generation == self.generation else { return }
            status = .unavailable
        }
    }
    private func observeSession() {
        removeObservers()
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVCaptureSession.wasInterruptedNotification, object: session, queue: .main) { [weak self] _ in
            Task { @MainActor in if self?.status == .running { self?.status = .unavailable } }
        })
        observers.append(center.addObserver(forName: AVCaptureSession.interruptionEndedNotification, object: session, queue: .main) { [weak self] _ in
            Task { @MainActor in if self?.status == .unavailable, self?.session.isRunning == true { self?.status = .running } }
        })
        observers.append(center.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: .main) { [weak self] _ in
            Task { @MainActor in if self?.status != .idle { self?.status = .unavailable } }
        })
    }
    private func removeObservers() {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers.removeAll()
    }
    func stop() async {
        removeObservers()
        generation = UUID(); status = .idle; projection = nil
        await worker.stop()
    }
}

import SwiftUI

struct CameraPreview: UIViewRepresentable {
    let capture: SkyCameraCapture
    let onProjection: (Float) -> Void
    func makeUIView(context: Context) -> PreviewSurface {
        let view = PreviewSurface()
        view.preview?.session = capture.session
        view.preview?.videoGravity = .resizeAspectFill
        return view
    }
    func updateUIView(_ view: PreviewSurface, context: Context) {
        view.projection = capture.projection
        view.onProjection = onProjection
        view.setNeedsLayout()
    }
    static func dismantleUIView(_ view: PreviewSurface, coordinator: ()) {
        view.preview?.session = nil
    }
}

@MainActor
final class PreviewSurface: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    var preview: AVCaptureVideoPreviewLayer? { layer as? AVCaptureVideoPreviewLayer }
    var projection: CameraProjection?
    var onProjection: ((Float) -> Void)?
    private var previousFOV: Float?
    override func layoutSubviews() {
        super.layoutSubviews()
        guard let orientation = window?.windowScene?.interfaceOrientation,
              let connection = preview?.connection, bounds.height > 0 else { return }
        let videoOrientation: AVCaptureVideoOrientation
        switch orientation {
        case .landscapeLeft: videoOrientation = .landscapeLeft
        case .landscapeRight: videoOrientation = .landscapeRight
        case .portraitUpsideDown: videoOrientation = .portraitUpsideDown
        default: videoOrientation = .portrait
        }
        if connection.isVideoOrientationSupported { connection.videoOrientation = videoOrientation }
        if let fov = projection?.verticalFOV(viewAspect: Float(bounds.width/bounds.height), portrait: !orientation.isLandscape), fov != previousFOV {
            previousFOV = fov
            // Avoid publishing observable state from within a SwiftUI layout pass.
            Task { @MainActor [weak self] in self?.onProjection?(fov) }
        }
    }
}
