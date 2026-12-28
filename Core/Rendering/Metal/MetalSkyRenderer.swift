import MetalKit
import QuartzCore
import simd
import AstronomyEngine
import os
import UIKit

struct SkyRendererError: LocalizedError {
    let stage: String
    let detail: String
    let underlying: (any Error)?

    init(_ stage: String, _ detail: String, underlying: (any Error)? = nil) {
        self.stage = stage
        self.detail = detail
        self.underlying = underlying
    }

    var errorDescription: String? {
        let reason = underlying.map { " | " + SkyMetalDiagnostics.describe($0) } ?? ""
        return "stage=\(stage) detail=\(detail)\(reason)"
    }
}

enum SkyMetalDiagnostics {
    static let logger = Logger(subsystem: "app.skyexplorer", category: "MetalBackend")

    static func describe(_ error: any Error) -> String {
        if let error = error as? SkyRendererError { return error.errorDescription ?? error.detail }
        let nsError = error as NSError
        var description = "\(nsError.domain) (\(nsError.code)): \(nsError.localizedDescription) | userInfo=\(nsError.userInfo)"
        if let encoders = nsError.userInfo[MTLCommandBufferEncoderInfoErrorKey] as? [any MTLCommandBufferEncoderInfo] {
            for encoder in encoders {
                description += " | encoder=\(encoder.label) state=\(encoder.errorState.rawValue) signposts=\(encoder.debugSignposts)"
            }
        }
        return description
    }

    static func failure(_ stage: String, _ error: any Error) {
        let description = describe(error)
        // Compiler diagnostics can exceed an individual unified-log message.
        // Preserve the full text in numbered chunks, without logging per frame.
        var remaining = description[...]
        var part = 1
        while !remaining.isEmpty {
            let chunk = String(remaining.prefix(700))
            logger.error("stage=\(stage, privacy: .public) part=\(part) error=\(chunk, privacy: .public)")
            remaining = remaining.dropFirst(chunk.count)
            part += 1
        }
    }
}

/// Completion handlers run on Metal's callback threads. Keep the one-time and
/// rate-limit state synchronized without dispatching successful frames to the UI.
private struct MetalExecutionDiagnostics: Sendable {
    private struct State: Sendable {
        var loggedSuccess = false
        var loggedPresentation = false
        var consecutiveFailures = 0
        var lastFailureLog: CFTimeInterval = -.infinity
    }
    private let state = OSAllocatedUnfairLock(initialState: State())

    var hasPersistentFailure: Bool { state.withLock { $0.consecutiveFailures >= 3 } }
    #if !targetEnvironment(simulator)
    var pendingFirstPresentation: Bool { state.withLock { !$0.loggedPresentation } }

    func presented(_ drawable: any MTLDrawable) {
        guard drawable.presentedTime > 0 else { return }
        let first = state.withLock { state in
            guard !state.loggedPresentation else { return false }
            state.loggedPresentation = true
            return true
        }
        if first { SkyMetalDiagnostics.logger.notice("event=first_drawable_presented time=\(drawable.presentedTime)") }
    }
    #endif

    func completed(_ buffer: any MTLCommandBuffer) -> SkyRendererError? {
        if buffer.status == .completed {
            let first = state.withLock { state in
                state.consecutiveFailures = 0
                guard !state.loggedSuccess else { return false }
                state.loggedSuccess = true
                return true
            }
            if first {
                SkyMetalDiagnostics.logger.notice("event=first_gpu_frame status=completed gpu_start=\(buffer.gpuStartTime) gpu_end=\(buffer.gpuEndTime)")
            }
            return nil
        }
        let error = SkyRendererError("gpu_completion", "command buffer status=\(buffer.status.rawValue) label=\(buffer.label ?? "unlabeled")", underlying: buffer.error)
        let nsError = buffer.error as NSError?
        // iOS can deny GPU work during a background transition. Retry when active.
        let backgroundDenied = nsError?.domain == MTLCommandBufferErrorDomain && nsError?.code == Int(MTLCommandBufferError.notPermitted.rawValue)
        let now = CACurrentMediaTime()
        let outcome = state.withLock { state in
            if backgroundDenied { state.consecutiveFailures = 0 }
            else { state.consecutiveFailures += 1 }
            let terminal = !backgroundDenied && state.consecutiveFailures >= 3
            let shouldLog = now - state.lastFailureLog >= 5
            if shouldLog { state.lastFailureLog = now }
            return (shouldLog, terminal && (state.consecutiveFailures == 3 || shouldLog))
        }
        if outcome.0 { SkyMetalDiagnostics.failure("gpu_completion", error) }
        return outcome.1 ? error : nil
    }
}


@MainActor
final class MetalSkyRenderer: NSObject, MTKViewDelegate {
    private let commandQueue: any MTLCommandQueue
    private let backgroundPipeline: any MTLRenderPipelineState
    private let groundPipeline: any MTLRenderPipelineState
    private let landscapePipeline: (any MTLRenderPipelineState)?
    private let starPipeline: any MTLRenderPipelineState
    private let deepSkyPipeline: (any MTLRenderPipelineState)?
    private var deepSkyBuffer: (any MTLBuffer)?
    private var deepSkyIdentity: UUID?
    var rendersDeepSkyMarkers: Bool { deepSkyPipeline != nil && deepSkyBuffer != nil }
    private var starCandidates = SkyVisibilityCache()
    private struct IndexSlot {
        let buffer: any MTLBuffer
        let available = DispatchSemaphore(value: 1)
        var generation = -1
    }
    private var indexSlots: [IndexSlot] = []
    private var frameCamera = SkyCamera()
    private(set) var frameSolarObjects: [SolarRenderObject] = []
    private let linePipeline: (any MTLRenderPipelineState)?
    private let solarPipeline: (any MTLRenderPipelineState)?
    var rendersSolarDiscs: Bool { solarPipeline != nil }
    private let additiveArtworkPipeline: (any MTLRenderPipelineState)?
    private let artworkPipeline: (any MTLRenderPipelineState)?
    private let sparklePipeline: (any MTLRenderPipelineState)?
    private var cinematicFocus = CinematicFocusFrame()
    private var cinematicTime: Float = -1
    private var solarVertices: [SolarBodyVertex] = []
    private var solarIdentity: UUID?
    private var solarFlags: SIMD4<UInt8> = .zero
    private var solarAnimationRunning = false
    private var buffers = SkyMetalResources.CatalogBuffers()
    private var artworkLookup: [ConstellationID: SkyMetalResources.ArtworkBuffer] = [:]
    var activeArtworks = ArtworkDisplayList()
    private var starBuffer: (any MTLBuffer)? { buffers.stars }
    private var lineBuffer: (any MTLBuffer)? { buffers.lines }
    private var endpointBuffer: (any MTLBuffer)? { buffers.endpoints }
    private var endpointCount: Int { buffers.endpointCount }
    private var catalogIdentity: UUID?
    private let session: SkyCameraSession
    private var input = SkyRenderInput()
    private var camera: SkyCamera { frameCamera }
    private var lineOpacity: Float = 0
    private var selectedLineOpacity: Float = 0
    private var lineFade: (start: SIMD2<Float>, end: SIMD2<Float>, began: CFTimeInterval)?
    private var active = true
    var onViewportChanged: (() -> Void)?
    var onFailure: ((any Error) -> Void)?
    private let executionDiagnostics = MetalExecutionDiagnostics()
    private let commandDescriptor: MTLCommandBufferDescriptor
    private var loggedSubmission = false
    private var lastFrameFailureLog: [String: CFTimeInterval] = [:]
    private var consecutiveEncodingFailures = 0
    private(set) var submittedFrame = false
    #if DEBUG
    private var horizonMetrics = SkyRenderMetrics.Horizon()
    #endif
    var needsAnimationFrame: Bool { lineFade != nil || solarAnimationRunning }

    init(view: MTKView, session: SkyCameraSession) throws {
        self.session = session
        let layouts = "uniforms=\(MemoryLayout<SkyUniforms>.stride) stars=\(MemoryLayout<StarVertex>.stride) solar=\(MemoryLayout<SolarBodyVertex>.stride) artwork=\(MemoryLayout<SkyArtworkVertex>.stride)"
        guard MemoryLayout<SkyUniforms>.stride == 176,
              MemoryLayout<SkyUniforms>.offset(of: \.cameraToWorld) == 48,
              MemoryLayout<SkyUniforms>.offset(of: \.projection) == 96,
              MemoryLayout<SkyUniforms>.offset(of: \.options) == 112,
              MemoryLayout<SkyUniforms>.offset(of: \.atmosphere) == 128,
              MemoryLayout<SkyUniforms>.offset(of: \.display) == 144,
              MemoryLayout<SkyUniforms>.offset(of: \.belowLimits) == 160,
              MemoryLayout<StarVertex>.stride == 32, MemoryLayout<StarVertex>.offset(of: \.color) == 16,
              MemoryLayout<SolarBodyVertex>.stride == 64, MemoryLayout<SolarBodyVertex>.offset(of: \.colorAndMagnitude) == 16,
              MemoryLayout<SolarBodyVertex>.offset(of: \.lightAndKind) == 32, MemoryLayout<SolarBodyVertex>.offset(of: \.poleAndRing) == 48,
              MemoryLayout<SkyArtworkVertex>.stride == 32, MemoryLayout<SkyArtworkVertex>.offset(of: \.uv) == 16 else {
            throw SkyRendererError("buffer_layout", layouts)
        }
        SkyMetalDiagnostics.logger.notice("stage=buffer_layout status=valid \(layouts, privacy: .public)")
        guard session.resources.device != nil else { throw SkyRendererError("device", "MTLCreateSystemDefaultDevice returned nil") }
        // Load once during initialization. Resource failure is local to the sky layer.
        _ = session.resources.milkyWayTexture
        let descriptor = MTLCommandBufferDescriptor()
        #if DEBUG
        descriptor.errorOptions = .encoderExecutionStatus
        #endif
        commandDescriptor = descriptor
        let pipelines = try session.resources.prepare(format: view.colorPixelFormat)
        commandQueue = pipelines.queue
        backgroundPipeline = pipelines.background
        groundPipeline = pipelines.ground
        landscapePipeline = pipelines.landscape
        starPipeline = pipelines.stars
        deepSkyPipeline = pipelines.deepSky
        linePipeline = pipelines.lines
        solarPipeline = pipelines.solar
        additiveArtworkPipeline = pipelines.additiveArtwork
        artworkPipeline = pipelines.artwork
        sparklePipeline = pipelines.sparkles
        super.init()
        view.delegate = self
    }

    func update(_ input: SkyRenderInput, active: Bool, reduceMotion: Bool) {
        if catalogIdentity != input.catalog?.identity {
            do {
                buffers = try session.resources.buffers(for: input.catalog)
                artworkLookup = Dictionary(buffers.artwork.map { ($0.geometry.id, $0) }, uniquingKeysWith: { first, _ in first })
                catalogIdentity = input.catalog?.identity
                indexSlots.removeAll()
                if let count = input.catalog?.vertices.count, let device = session.resources.device, count > 0 {
                    for _ in 0..<3 {
                        guard let buffer = device.makeBuffer(length: count * MemoryLayout<UInt32>.stride, options: .storageModeShared) else {
                            SkyMetalDiagnostics.logger.error("stage=index_buffer status=allocation_failed recovery=magnitude_prefix")
                            break
                        }
                        indexSlots.append(IndexSlot(buffer: buffer))
                    }
                }
            } catch {
                onFailure?(error)
                return
            }
        }
        if deepSkyIdentity != input.deepSkyCatalog?.identity {
            deepSkyBuffer = deepSkyPipeline == nil ? nil : session.resources.buffer(for: input.deepSkyCatalog)
            deepSkyIdentity = input.deepSkyCatalog?.identity
        }
        let changedSelection = self.input.selectedConstellationID != input.selectedConstellationID
        self.input = input
        self.active = active
        if active && !input.cameraMode && landscapePipeline != nil {
            session.resources.requestLandscape { [weak self] in self?.onViewportChanged?() }
        }
        let flags = SIMD4<UInt8>(input.showsSun ? 1 : 0,input.showsMoon ? 1 : 0,input.showsPlanets ? 1 : 0,input.showsBelow ? 1 : 0)
        if solarIdentity != input.solarSystem?.identity || flags != solarFlags || (!active || reduceMotion) && solarAnimationRunning {
            solarIdentity = input.solarSystem?.identity; solarFlags = flags
            solarAnimationRunning = active && !reduceMotion && input.solarSystem?.isTransitioning == true
            let objects = solarAnimationRunning ? input.solarSystem?.displayObjects : input.solarSystem?.objects
            frameSolarObjects = objects ?? []
            solarVertices = frameSolarObjects.filter { SolarSystemRenderer.visible($0,input:input) }.map(\.vertex)
        }
        let desired = SIMD2<Float>(input.showsConstellations ? input.constellationOpacity * SkyVisualStyle.unfocusedLineOpacity * (input.selectedConstellationID == nil ? 1 : 0.55) : 0,
                                    input.showsConstellations && input.selectedConstellationID != nil ? 0.90 : 0)
        if !active || reduceMotion { lineOpacity = desired.x; selectedLineOpacity = desired.y; lineFade = nil }
        else if changedSelection || desired != (lineFade?.end ?? SIMD2(lineOpacity, selectedLineOpacity)) {
            if changedSelection { selectedLineOpacity = 0 }
            lineFade = (SIMD2(lineOpacity, selectedLineOpacity), desired, CACurrentMediaTime())
        }
    }

    /// The owning CADisplayLink advances all renderer-only fades once per display frame.
    func advanceFrame(timestamp: CFTimeInterval) -> Bool {
        var changed = false
        if let fade = lineFade {
            let t = min(1, max(0, Float(timestamp - fade.began) / 0.2))
            let opacity = fade.start + (fade.end - fade.start) * t
            lineOpacity = opacity.x; selectedLineOpacity = opacity.y
            if t >= 1 { lineFade = nil }
            changed = true
        }
        if solarAnimationRunning {
            frameSolarObjects = input.solarSystem?.displayObjects ?? []
            solarVertices = frameSolarObjects.filter { SolarSystemRenderer.visible($0,input:input) }.map(\.vertex)
            if input.solarSystem?.isTransitioning != true { solarAnimationRunning = false }
            changed = true
        }
        return changed
    }

    func prepareFrame(camera: SkyCamera, focus: CinematicFocusFrame, time: TimeInterval, twinkling: Bool) {
        frameCamera = camera
        cinematicFocus = focus
        cinematicTime = twinkling ? Float(time) : -1
    }

    func canLoadArtwork(_ mesh: SkyArtworkGeometry) -> Bool {
        pipeline(for: mesh.artwork) != nil && artworkLookup[mesh.id] != nil
    }

    private func pipeline(for artwork: ConstellationArtwork) -> (any MTLRenderPipelineState)? {
        artwork.effectiveBlend == .additive ? additiveArtworkPipeline : artworkPipeline
    }

    private func frameFailure(_ stage: String, detail: String, encodingFailure: Bool = false) {
        let now = CACurrentMediaTime()
        let error = SkyRendererError(stage, detail)
        if encodingFailure { consecutiveEncodingFailures += 1 }
        if now - (lastFrameFailureLog[stage] ?? -.infinity) >= 5 || (encodingFailure && consecutiveEncodingFailures == 3) {
            lastFrameFailureLog[stage] = now
            SkyMetalDiagnostics.failure(stage, error)
        }
        if encodingFailure && consecutiveEncodingFailures >= 3 { onFailure?(error) }
    }

    /// The global catalog is magnitude sorted, so region ranges would be highly
    /// fragmented. Compact indices preserve order and use one draw call. Avoid
    /// waiting for the GPU: when all slots are busy, use the original prefix.
    private func encodeCulledStars(count: Int, view: MTKView, encoder: any MTLRenderCommandEncoder,
                                   commandBuffer: any MTLCommandBuffer) -> Int? {
        guard count >= 8000, camera.verticalFieldOfViewDegrees < 35,
              !indexSlots.isEmpty, let catalog = input.catalog else { return nil }
        let cap = SkyVisibilityCap(input: input, camera: camera, size: view.bounds.size, padding: 24)
        starCandidates.update(identity: catalog.identity, cap: cap, index: catalog.spatialIndex, timestamp: CACurrentMediaTime())
        let visible = starCandidates.prefixCount(below: count)
        guard visible < count / 2 else { return nil }
        if visible == 0 { return 0 }
        for index in indexSlots.indices {
            let semaphore = indexSlots[index].available
            guard semaphore.wait(timeout: .now()) == .success else { continue }
            let buffer = indexSlots[index].buffer
            if indexSlots[index].generation != starCandidates.generation {
                starCandidates.indices.withUnsafeBytes { bytes in
                    if let address = bytes.baseAddress { buffer.contents().copyMemory(from: address, byteCount: bytes.count) }
                }
                indexSlots[index].generation = starCandidates.generation
            }
            commandBuffer.addCompletedHandler { _ in semaphore.signal() }
            encoder.drawIndexedPrimitives(type: .point, indexCount: visible, indexType: .uint32, indexBuffer: buffer, indexBufferOffset: 0)
            return visible
        }
        return nil
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) { onViewportChanged?() }

    func draw(in view: MTKView) {
        submittedFrame = false
        let timing = SkyRenderMetrics.begin()
        var drawCalls = 0, submittedStars = 0, submittedDeepSky = 0
        guard active, view.drawableSize.height > 0, view.bounds.width > 0 else { return }
        guard let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable else {
            frameFailure("drawable", detail: "Render pass or drawable temporarily unavailable; will retry")
            return
        }
        guard let commandBuffer = commandQueue.makeCommandBuffer(descriptor: commandDescriptor) else {
            frameFailure("command_buffer", detail: "Command queue could not allocate command buffer", encodingFailure: true)
            return
        }
        commandBuffer.label = "SkyExplorer frame"
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else {
            frameFailure("render_encoder", detail: "Could not create render command encoder", encodingFailure: true)
            return
        }
        encoder.label = "SkyExplorer sky pass"
        consecutiveEncodingFailures = 0

        var uniforms = SkyUniforms(
            equatorialToWorld: input.equatorialToWorld,
            cameraToWorld: camera.projectionBasis,
            projection: SIMD4(camera.tangentHalfFOV, Float(view.drawableSize.width / view.drawableSize.height),
                              Float(view.drawableSize.width / view.bounds.width), input.effectiveMagnitude(camera: camera)),
            options: SIMD4(input.showsBelow ? 1 : 0, input.showsHorizon ? 1 : 0, input.brightness, 0),
            atmosphere: SIMD4(input.atmosphere && !input.cameraMode ? input.solarAltitude : -90,
                              input.atmosphere && !input.cameraMode ? input.extinction : 0,
                              input.atmosphere && !input.cameraMode ? input.lightPollution : 0,
                              input.milkyWay && !input.cameraMode && session.resources.milkyWayTexture != nil ? 1 : 0),
            display: SIMD4(input.refraction ? 1 : 0, cinematicTime, input.cinematicEffects && !input.cameraMode ? 1 : 0, cinematicFocus.stars),
            belowLimits: SIMD4(input.stellarFadeLimit(camera: camera, below: true),
                               input.effectiveMagnitude(camera: camera, below: true), 0, 0)
        )

        let ground = SkyGroundProjection(camera: camera, aspect: uniforms.projection.y, showsBelow: input.showsBelow)
        encoder.setRenderPipelineState(backgroundPipeline)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<SkyUniforms>.stride, index: 0)
        // These directions share the exact solar snapshot used for the discs.
        // Hiding an object does not remove its atmospheric illumination.
        var sunlight = SIMD4<Float>.zero
        var moonlight = SIMD4<Float>.zero
        if input.atmosphere, !input.cameraMode {
            if let sun = frameSolarObjects.first(where: { $0.body == .sun }) {
                let d = sun.direction
                sunlight = SIMD4(d.x, d.y, d.z, min(1, max(0, (input.solarAltitude + 18) / 18)))
            }
            if let moon = frameSolarObjects.first(where: { $0.body == .moon }) {
                let d = moon.direction
                // Display scattering approximation driven by actual phase and
                // altitude, with no light contribution below the horizon.
                let altitudeFactor = min(1, max(0, d.y / 0.32))
                let phase = Float(min(1, max(0, moon.position.illuminatedFraction)))
                moonlight = SIMD4(d.x, d.y, d.z, pow(phase, 1.4) * altitudeFactor * altitudeFactor * (3 - 2 * altitudeFactor))
            }
        }
        encoder.setFragmentBytes(&sunlight,length:MemoryLayout<SIMD4<Float>>.stride,index:1)
        encoder.setFragmentBytes(&moonlight,length:MemoryLayout<SIMD4<Float>>.stride,index:2)
        var backgroundViewport = Float(view.drawableSize.height)
        encoder.setFragmentBytes(&backgroundViewport, length: MemoryLayout<Float>.stride, index: 3)
        if !input.cameraMode {
            encoder.setFragmentTexture(session.resources.milkyWayTexture, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            drawCalls += 1
        }

        var drewArtwork = false
        if input.showsArtwork, !activeArtworks.isEmpty {
            encoder.setVertexBytes(&uniforms,length:MemoryLayout<SkyUniforms>.stride,index:1)
            for slot in activeArtworks.prefix(MultiArtworkController.maxArtworks) {
                guard let mesh = artworkLookup[slot.id],
                      mesh.geometry.visible(camera:camera,transform:input.equatorialToWorld,aspect:uniforms.projection.y),
                      let pipeline = pipeline(for: mesh.geometry.artwork),
                      let loaded = session.resources.cachedTexture(for: mesh.geometry.artwork) else { continue }
                let artwork = mesh.geometry.artwork
                let texture = loaded.texture
                let baseOpacity = input.artworkOpacity + (0.45 - input.artworkOpacity) * slot.selectionWeight
                // Single authoritative opacity multiplier from MultiArtworkController (prevents snap on role swap).
                let opacity = baseOpacity * artwork.opacityMultiplier
                let reveal = slot.opacityFactor
                guard opacity * reveal > 0.001 else { continue }
                encoder.setRenderPipelineState(pipeline)
                var composition = SIMD4<Float>(artwork.effectiveBlend == .luminance ? 1 : 0,
                                               loaded.premultiplied ? 1 : 0,
                                               artwork.luminanceReveal == true ? max(0, (slot.edgeStrength - 0.25) / 0.75) : 0, reveal)
                encoder.setFragmentBytes(&composition, length: MemoryLayout<SIMD4<Float>>.stride, index: 1)
                let grayscale = texture.pixelFormat == .r8Unorm || texture.pixelFormat == .r8Unorm_srgb || texture.pixelFormat == .r16Unorm
                // style.y: 0 = disabled, [1,2] = legacy runtime grading + awakening, [2.5,3.5] = pre-graded edge awakening only.
                let artworkEffect: Float
                if uniforms.display.z > 0.5 {
                    let pulse = slot.edgeStrength * (0.22 + 0.58 * slot.awakening)
                    artworkEffect = (artwork.preGraded == true ? 2.5 : 1.0) + pulse
                } else {
                    artworkEffect = 0
                }
                var style = SIMD4(opacity, artworkEffect, grayscale ? 1 : 0, texture.pixelFormat == .r8Unorm ? 1 : 0)
                encoder.setVertexBuffer(mesh.buffer,offset:0,index:0)
                encoder.setFragmentTexture(texture,index:0)
                encoder.setFragmentBytes(&style,length:MemoryLayout<SIMD4<Float>>.stride,index:0)
                encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:mesh.geometry.vertices.count); drawCalls += 1
                drewArtwork = true
            }
        }
        if drewArtwork {
            let resources = session.resources
            let keys = activeArtworks
            resources.retainInFlight(keys: keys)
            commandBuffer.addCompletedHandler { _ in
                Task { @MainActor in resources.releaseInFlight(keys: keys) }
            }
        }
        var lineEffect = SIMD4<Float>.zero
        if input.showsBoundaries, let linePipeline, let boundaryBuffer = buffers.boundaries, buffers.boundaryVertexCount > 0 {
            encoder.setRenderPipelineState(linePipeline)
            encoder.setVertexBuffer(boundaryBuffer, offset: 0, index: 0)
            encoder.setVertexBytes(&uniforms,length:MemoryLayout<SkyUniforms>.stride,index:1)
            var style = SIMD4<Float>(Float(view.drawableSize.width), Float(view.drawableSize.height), 0.18, uniforms.projection.z)
            encoder.setVertexBytes(&style,length:MemoryLayout<SIMD4<Float>>.stride,index:2)
            encoder.setVertexBytes(&lineEffect,length:MemoryLayout<SIMD4<Float>>.stride,index:3)
            encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:buffers.boundaryVertexCount/2*6); drawCalls += 1
        }
        if lineOpacity > 0.001 || selectedLineOpacity > 0.001, let linePipeline, let lineBuffer, let catalog = input.catalog, !catalog.constellationVertices.isEmpty {
            encoder.setRenderPipelineState(linePipeline)
            encoder.setVertexBuffer(lineBuffer, offset: 0, index: 0)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<SkyUniforms>.stride, index: 1)
            var style = SIMD4<Float>(Float(view.drawableSize.width), Float(view.drawableSize.height),
                                     lineOpacity, uniforms.projection.z * 1.6)
            encoder.setVertexBytes(&style, length: MemoryLayout<SIMD4<Float>>.stride, index: 2)
            encoder.setVertexBytes(&lineEffect, length: MemoryLayout<SIMD4<Float>>.stride, index: 3)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: catalog.constellationVertices.count / 2 * 6); drawCalls += 1
            if let selected = catalog.constellations.objects.first(where: { $0.definition.id == input.selectedConstellationID }), !selected.range.isEmpty {
                style.z = selectedLineOpacity
                style.w = uniforms.projection.z * 2
                encoder.setVertexBytes(&style, length: MemoryLayout<SIMD4<Float>>.stride, index: 2)
                encoder.drawPrimitives(type: .triangle, vertexStart: selected.range.lowerBound / 2 * 6, vertexCount: selected.range.count / 2 * 6); drawCalls += 1
            }
        }

        if uniforms.display.z > 0.5, input.showsConstellations, cinematicFocus.lines > 0.001,
           let linePipeline, let lineBuffer, let item = input.catalog?.constellations.objects.first(where: { $0.definition.id == cinematicFocus.id }), !item.range.isEmpty {
            encoder.setRenderPipelineState(linePipeline)
            encoder.setVertexBuffer(lineBuffer, offset: 0, index: 0)
            // Reuse the existing per-draw animation component for pulse strength;
            // subsequent star draws receive their original focus opacity.
            var focusedUniforms = uniforms
            focusedUniforms.display.w = cinematicFocus.awakening
            encoder.setVertexBytes(&focusedUniforms, length: MemoryLayout<SkyUniforms>.stride, index: 1)
            var style = SIMD4(Float(view.drawableSize.width), Float(view.drawableSize.height),
                              min(0.78, input.constellationOpacity + 0.22) * cinematicFocus.lines, uniforms.projection.z * (3 + 0.7 * cinematicFocus.awakening))
            lineEffect = SIMD4(Float(item.range.lowerBound / 2), Float(item.range.count / 2), cinematicFocus.lines, cinematicFocus.awakening > 0.001 ? cinematicFocus.age : -1)
            encoder.setVertexBytes(&style, length: MemoryLayout<SIMD4<Float>>.stride, index: 2)
            encoder.setVertexBytes(&lineEffect, length: MemoryLayout<SIMD4<Float>>.stride, index: 3)
            encoder.drawPrimitives(type: .triangle, vertexStart: item.range.lowerBound / 2 * 6, vertexCount: item.range.count / 2 * 6)
            drawCalls += 1
        }

        // Star-only uniforms reuse the background horizon flag for AR
        // compositing. Keep the existing 24-point culling margin equal to
        // the maximum optical radius in skyStarVertex.
        uniforms.options.y = input.cameraMode ? 1 : 0
        let magnitudeLimit = uniforms.projection.w
        uniforms.projection.w = input.stellarFadeLimit(camera: camera)
        #if DEBUG
        var compactCount: Int?
        #endif
        if let starBuffer {
            let count = input.visibleVertexCount(camera: camera)
            encoder.setRenderPipelineState(starPipeline)
            encoder.setVertexBuffer(starBuffer, offset: 0, index: 0)
            if count > 0 {
                var starUniforms = uniforms
                starUniforms.options.w = input.showsConstellations ? 0 : -1
                starUniforms.display.w = Float(input.selectedIndex ?? -1)
                encoder.setVertexBytes(&starUniforms, length: MemoryLayout<SkyUniforms>.stride, index: 1)
                if let culled = encodeCulledStars(count: count, view: view, encoder: encoder, commandBuffer: commandBuffer) {
                    #if DEBUG
                    compactCount = culled
                    #endif
                    submittedStars += culled
                    if culled > 0 { drawCalls += 1 }
                    // A selected bright object near a boundary is covered by the padded cap.
                } else {
                    encoder.drawPrimitives(type: .point, vertexStart: 0, vertexCount: count)
                    submittedStars += count; drawCalls += 1
                }
            }
            // A deliberately selected faint star is drawn individually, without admitting every brighter catalog entry.
            if let index = input.selectedIndex, index >= count {
                uniforms.options.w = 1
                encoder.setVertexBytes(&uniforms, length: MemoryLayout<SkyUniforms>.stride, index: 1)
                encoder.drawPrimitives(type: .point, vertexStart: index, vertexCount: 1); submittedStars += 1; drawCalls += 1
            }
        }
        if input.showsConstellations, let endpointBuffer, endpointCount > 0 {
            uniforms.options.w = input.showsStars ? 2 : 3
            encoder.setRenderPipelineState(starPipeline)
            encoder.setVertexBuffer(endpointBuffer, offset: 0, index: 0)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<SkyUniforms>.stride, index: 1)
            encoder.drawPrimitives(type: .point, vertexStart: 0, vertexCount: endpointCount); submittedStars += endpointCount; drawCalls += 1
        }
        if uniforms.display.z > 0.5, input.showsStars, cinematicFocus.stars > 0.001, let id = cinematicFocus.id,
           let range = buffers.focusRanges[id], !range.isEmpty, let indices = buffers.focusIndices, let starBuffer {
            uniforms.options.w = 4 + cinematicFocus.awakening
            encoder.setRenderPipelineState(starPipeline)
            encoder.setVertexBuffer(starBuffer, offset: 0, index: 0)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<SkyUniforms>.stride, index: 1)
            encoder.drawIndexedPrimitives(type: .point, indexCount: range.count, indexType: .uint32, indexBuffer: indices,
                                          indexBufferOffset: range.lowerBound * MemoryLayout<UInt32>.stride)
            submittedStars += range.count; drawCalls += 1
        }
        if uniforms.display.z > 0.5, input.showsConstellations, cinematicFocus.sparks, let sparklePipeline,
           let anchor = input.catalog?.constellations.objects.first(where: { $0.definition.id == cinematicFocus.id })?.anchor {
            encoder.setRenderPipelineState(sparklePipeline)
            var parameters = SIMD4(anchor.x, anchor.y, anchor.z, cinematicFocus.age)
            var viewport = SIMD2(Float(view.drawableSize.width), Float(view.drawableSize.height))
            var particleUniforms = uniforms
            particleUniforms.display.w = cinematicFocus.sparkleOpacity
            encoder.setVertexBytes(&particleUniforms, length: MemoryLayout<SkyUniforms>.stride, index: 0)
            encoder.setVertexBytes(&parameters, length: MemoryLayout<SIMD4<Float>>.stride, index: 1)
            encoder.setVertexBytes(&viewport, length: MemoryLayout<SIMD2<Float>>.stride, index: 2)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: 16)
            drawCalls += 1
        }
        uniforms.projection.w = magnitudeLimit
        if input.showsDeepSky, let deepSkyPipeline, let deepSkyBuffer, let catalog = input.deepSkyCatalog, !catalog.vertices.isEmpty {
            uniforms.options.w = 0
            encoder.setRenderPipelineState(deepSkyPipeline)
            encoder.setVertexBuffer(deepSkyBuffer, offset: 0, index: 0)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<SkyUniforms>.stride, index: 1)
            let selected = input.selectedDeepSky.flatMap { catalog.objectIndices[$0.id] } ?? -1
            var marker = SIMD4(Float(view.bounds.width), Float(view.bounds.height), camera.verticalFieldOfViewDegrees, Float(selected))
            encoder.setVertexBytes(&marker, length: MemoryLayout<SIMD4<Float>>.stride, index: 2)
            let rgb = SkyVisualStyle.deepSkyLinearTint
            var tint = SIMD4(rgb.x, rgb.y, rgb.z, SkyVisualStyle.deepSkyOpacity(fov: camera.verticalFieldOfViewDegrees))
            encoder.setFragmentBytes(&tint, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
            encoder.drawPrimitives(type: .point, vertexStart: 0, vertexCount: catalog.vertices.count)
            submittedDeepSky = catalog.vertices.count; drawCalls += 1
        }
        if let solarPipeline, !solarVertices.isEmpty {
            encoder.setRenderPipelineState(solarPipeline)
            // Nine dynamic bodies use an inline buffer copied by Metal; no per-frame ephemeris or resource allocation.
            solarVertices.withUnsafeBytes { bytes in
                if let address = bytes.baseAddress { encoder.setVertexBytes(address,length:bytes.count,index:0) }
            }
            encoder.setVertexBytes(&uniforms,length:MemoryLayout<SkyUniforms>.stride,index:1)
            var viewport = SIMD4<Float>(Float(view.drawableSize.width),Float(view.drawableSize.height),uniforms.projection.z,input.showsPlanetGlow ? 1 : 0)
            encoder.setVertexBytes(&viewport,length:MemoryLayout<SIMD4<Float>>.stride,index:2)
            encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:solarVertices.count*6); drawCalls += 1
        }
        // Composite once over every celestial layer in the same sRGB attachment.
        // No depth writes, intermediate target or additional render pass.
        let landscape = landscapePipeline == nil ? nil : session.resources.landscape
        if !input.cameraMode, var strip = landscape == nil ? ground.strip : ground.landscapeStrip {
            var surface = SIMD4(ground.opacity, SkyGroundProjection.eyeHeight, input.showsHorizon ? 1 : 0, 0)
            if let landscape, let landscapePipeline {
                encoder.setRenderPipelineState(landscapePipeline)
                encoder.setFragmentTexture(landscape.meadow, index: 0)
                encoder.setFragmentTexture(landscape.ridge, index: 1)
            } else {
                encoder.setRenderPipelineState(groundPipeline)
            }
            encoder.setVertexBytes(&strip, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<SkyUniforms>.stride, index: 0)
            encoder.setFragmentBytes(&sunlight, length: MemoryLayout<SIMD4<Float>>.stride, index: 1)
            encoder.setFragmentBytes(&moonlight, length: MemoryLayout<SIMD4<Float>>.stride, index: 2)
            encoder.setFragmentBytes(&surface, length: MemoryLayout<SIMD4<Float>>.stride, index: 3)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            drawCalls += 1
        }
        #if DEBUG
        horizonMetrics.record(input: input, camera: camera, plane: ground, viewport: view.bounds.size,
                              milkyWay: uniforms.atmosphere.w > 0.5, landscape: landscape != nil,
                              starBuffer: starBuffer != nil, compactCount: compactCount, indices: starCandidates.indices,
                              deepSkySubmitted: submittedDeepSky, solar: frameSolarObjects, artwork: activeArtworks.count)
        #endif
        encoder.endEncoding()
        let diagnostics = executionDiagnostics
        #if !targetEnvironment(simulator)
        if diagnostics.pendingFirstPresentation {
            drawable.addPresentedHandler { drawable in diagnostics.presented(drawable) }
        }
        #endif
        commandBuffer.present(drawable)
        SkyRenderMetrics.render(start: timing, stars: submittedStars, deepSky: submittedDeepSky, draws: drawCalls,
                                candidates: starCandidates.indices.count, hits: starCandidates.hits, invalidations: starCandidates.invalidations, commandBuffer: commandBuffer)
        commandBuffer.addCompletedHandler { [weak self] buffer in
            guard let error = diagnostics.completed(buffer) else { return }
            Task { @MainActor [weak self] in
                guard let self, self.active, diagnostics.hasPersistentFailure else { return }
                self.onFailure?(error)
            }
        }
        commandBuffer.commit()
        submittedFrame = true
        if !loggedSubmission {
            loggedSubmission = true
            SkyMetalDiagnostics.logger.notice("event=first_metal_submission encoded=true presentation_requested=true committed=true draws=\(drawCalls)")
        }
    }
}

/// Enable with SKYEXPLORER_RENDER_METRICS=1 in the Debug scheme environment.
/// Release builds and normal Debug sessions do not sample clocks or log frames.
enum SkyRenderMetrics {
    #if DEBUG
    private static let enabled = ProcessInfo.processInfo.environment["SKYEXPLORER_RENDER_METRICS"] == "1"
    private static let log = OSLog(subsystem: "app.skyexplorer", category: "Rendering")
    #endif

    #if DEBUG
    /// Sample only on a setting/resource change or when entering a new
    /// altitude band. Counts describe submissions, not GPU-visible pixels.
    struct Horizon {
        private struct State: Equatable {
            let band: Int
            let below: Bool
            let camera: Bool
            let map: Bool
            let landscape: Bool
            let stars: Bool
            let catalog: UUID?
            let deepSky: UUID?
            let atmosphere: Bool
        }
        private var previous: State?

        mutating func record(input: SkyRenderInput, camera: SkyCamera, plane: SkyGroundProjection,
                             viewport: CGSize, milkyWay: Bool, landscape: Bool, starBuffer: Bool,
                             compactCount: Int? = nil, indices: [UInt32] = [], deepSkySubmitted: Int,
                             solar: [SolarRenderObject], artwork: Int, cpu: Bool = false) {
            guard SkyRenderMetrics.enabled else { return }
            let state = State(band: Int(floor(plane.altitude / 15)), below: input.showsBelow, camera: input.cameraMode,
                              map: milkyWay, landscape: landscape, stars: input.showsStars && starBuffer,
                              catalog: input.catalog?.identity, deepSky: input.deepSkyCatalog?.identity,
                              atmosphere: input.atmosphere)
            guard previous != state else { return }
            previous = state
            let cap = SkyVisibilityCap(input: input, camera: camera, size: viewport, padding: 24)
            let up = SIMD3(input.equatorialToWorld.columns.0.y, input.equatorialToWorld.columns.1.y,
                           input.equatorialToWorld.columns.2.y)
            let cosine = cos(cap.radius)
            func lower(_ vertex: StarVertex) -> Bool {
                let p = vertex.positionAndMagnitude
                return simd_dot(up, SIMD3(p.x,p.y,p.z)) < 0
            }
            func candidate(_ vertex: StarVertex) -> Bool {
                let p = vertex.positionAndMagnitude
                return lower(vertex) && simd_dot(cap.center, SIMD3(p.x,p.y,p.z)) >= cosine
            }
            var candidates = 0, submitted = 0, deepSky = 0
            if starBuffer, let catalog = input.catalog {
                let count = input.visibleVertexCount(camera: camera)
                for vertex in catalog.vertices.prefix(count) where candidate(vertex) { candidates += 1 }
                if let compactCount {
                    for index in indices.prefix(compactCount) where lower(catalog.vertices[Int(index)]) { submitted += 1 }
                } else {
                    for vertex in catalog.vertices.prefix(count) where lower(vertex) { submitted += 1 }
                }
            }
            if let catalog = input.deepSkyCatalog {
                for vertex in catalog.vertices.prefix(deepSkySubmitted) where lower(vertex) { deepSky += 1 }
            }
            let bodies = solar.lazy.filter { $0.direction.y < 0 && SolarSystemRenderer.visible($0, input: input) }.count
            let alpha: Float = input.cameraMode || plane.strip == nil ? 0 : plane.opacity
            let backend = cpu ? "core_graphics" : "metal"
            let blend = cpu ? "normal" : "one/oneMinusSourceAlpha"
            let mask = !milkyWay ? "off" : input.showsBelow ? "continuous" : "upper_only"
            SkyMetalDiagnostics.logger.notice("event=horizon backend=\(backend, privacy: .public) below=\(input.showsBelow) altitude=\(plane.altitude) ground_opacity=\(plane.opacity) shader_alpha_lower=\(alpha) blend=\(blend, privacy: .public) landscape=\(landscape) milky_way=\(mask, privacy: .public) lower_star_candidates=\(candidates) lower_star_submitted=\(submitted) lower_dso_submitted=\(deepSky) lower_solar=\(bodies) artwork_slots=\(artwork)")
        }
    }
    #endif

    static func begin() -> CFTimeInterval {
        #if DEBUG
        if enabled { return CACurrentMediaTime() }
        #endif
        return 0
    }

    static func frame(start: CFTimeInterval, interval: Double) {
        #if DEBUG
        guard start > 0 else { return }
        os_signpost(.event, log: log, name: "Sky frame", "interval_ms=%{public}.3f fps=%{public}.1f cpu_ms=%{public}.3f", interval * 1000, 1 / max(interval, 0.000001), (CACurrentMediaTime() - start) * 1000)
        #endif
    }

    static func annotations(start: CFTimeInterval, candidates: Int, hits: Int, invalidations: Int) {
        #if DEBUG
        guard start > 0 else { return }
        os_signpost(.event, log: log, name: "Sky annotations", "layout_ms=%{public}.3f candidates=%{public}ld hits=%{public}ld invalidations=%{public}ld", (CACurrentMediaTime() - start) * 1000, candidates, hits, invalidations)
        #endif
    }

    static func render(start: CFTimeInterval, stars: Int, deepSky: Int, draws: Int, candidates: Int, hits: Int, invalidations: Int, commandBuffer: any MTLCommandBuffer) {
        #if DEBUG
        guard start > 0 else { return }
        os_signpost(.event, log: log, name: "Sky render submission", "cpu_ms=%{public}.3f stars=%{public}ld dso=%{public}ld draws=%{public}ld candidates=%{public}ld hits=%{public}ld invalidations=%{public}ld", (CACurrentMediaTime() - start) * 1000, stars, deepSky, draws, candidates, hits, invalidations)
        commandBuffer.addCompletedHandler { buffer in
            if buffer.gpuEndTime > buffer.gpuStartTime, buffer.gpuStartTime > 0 {
                os_signpost(.event, log: log, name: "Sky GPU execution", "gpu_ms=%{public}.3f", (buffer.gpuEndTime - buffer.gpuStartTime) * 1000)
            }
        }
        #endif
    }

    static func artworkEvent(_ event: String, id: String, detail: String = "") {
        #if DEBUG
        guard enabled else { return }
        os_signpost(.event, log: log, name: "Artwork lifecycle", "event=%{public}s id=%{public}s %{public}s", event, id, detail)
        #endif
    }
}
