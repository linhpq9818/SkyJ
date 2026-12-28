import ImageIO
import MetalKit
import UIKit
import os

/// One resource cache per retained sky session. Views may be recreated without rebuilding the catalog or pipelines.
@MainActor
final class SkyMetalResources {
    struct Pipelines {
        let queue: any MTLCommandQueue
        let background: any MTLRenderPipelineState
        let ground: any MTLRenderPipelineState
        let landscape: (any MTLRenderPipelineState)?
        let stars: any MTLRenderPipelineState
        let deepSky: (any MTLRenderPipelineState)?
        let lines: (any MTLRenderPipelineState)?
        let artwork: (any MTLRenderPipelineState)?
        let additiveArtwork: (any MTLRenderPipelineState)?
        let solar: (any MTLRenderPipelineState)?
        let sparkles: (any MTLRenderPipelineState)?
    }

    struct ArtworkBuffer {
        let geometry: SkyArtworkGeometry
        let buffer: any MTLBuffer
    }
    final class ArtworkTexture: @unchecked Sendable {
        let texture: any MTLTexture
        let premultiplied: Bool

        init(_ texture: any MTLTexture, premultiplied: Bool = false) {
            self.texture = texture
            self.premultiplied = premultiplied
        }
    }

    // Keep the focused texture resident while prefetching. A 4K RGBA8 chain
    // alone needs over 85 MiB, so use the actual allocation, including padding.
    private let artworkBudget = 96 * 1024 * 1024
    private var artworkTextures: [String: ArtworkTexture] = [:]
    private var artworkOrder: [String] = []
    private var artworkBytes = 0
    private var focusedKey: String?
    /// Active textures currently displayed (primary + up to 2 secondaries) are pinned against eviction.
    private var pinnedKeys = Set<String>()
    /// Textures referenced by submitted GPU command buffers remain pinned until completion.
    private var inFlightPins: [String: Int] = [:]

    func retainInFlight(keys: ArtworkDisplayList) {
        for slot in keys { inFlightPins[slot.textureKey, default: 0] += 1 }
    }

    func releaseInFlight(keys: ArtworkDisplayList) {
        for slot in keys {
            let key = slot.textureKey
            guard let count = inFlightPins[key] else { continue }
            if count <= 1 { inFlightPins.removeValue(forKey: key) }
            else { inFlightPins[key] = count - 1 }
        }
    }

    private func cacheArtwork(_ loaded: ArtworkTexture, key: String) {
        let cost = loaded.texture.allocatedSize
        let protectedKeys = pinnedKeys.union(inFlightPins.keys).union(focusedKey.map { [$0] } ?? [])
        let protectedCost = protectedKeys.reduce(0) { $0 + (artworkTextures[$1]?.texture.allocatedSize ?? 0) }
        guard cost <= artworkBudget, protectedKeys.contains(key) || cost + protectedCost <= artworkBudget else { return }
        while artworkBytes + cost > artworkBudget || artworkOrder.count >= 48 {
            guard let index = artworkOrder.firstIndex(where: { !protectedKeys.contains($0) }) else { return }
            let evicted = artworkOrder.remove(at: index)
            artworkBytes -= artworkTextures.removeValue(forKey: evicted)?.texture.allocatedSize ?? 0
            SkyRenderMetrics.artworkEvent("texture_evicted", id: evicted)
        }
        artworkTextures[key] = loaded
        artworkOrder.append(key)
        artworkBytes += cost
        SkyRenderMetrics.artworkEvent("texture_cached", id: key, detail: "bytes=\(cost)")
    }

    // Cancellation cannot interrupt an outstanding ImageIO decode or Metal
    // upload. Drain that work before allocating another full-resolution image.
    private var lastArtworkLoad: Task<Void, Never>?
    private var loadingTextures: [String: Task<Void, Never>] = [:]
    private var failedTextures = Set<String>()
    private var loadingImages: [String: Task<Void, Never>] = [:]
    private var failedImages = Set<String>()
    private static let maxFailedTextures = 64

    /// Pure cache lookup for the render loop; never decodes or allocates on the main thread.
    func cachedTexture(for artwork: ConstellationArtwork) -> ArtworkTexture? {
        artworkTextures[artwork.textureKey]
    }


    /// Pure cache lookup for the CoreGraphics fallback renderer.
    func cachedImage(for artwork: ConstellationArtwork) -> UIImage? {
        artworkImages.object(forKey: artwork.imageKey as NSString)
    }

    /// Lazily loads requested textures off the main thread and cancels obsolete requests.
    /// Expects `artworks` in priority order (primary first, then secondaries).
    func requestTextures(for artworks: [ConstellationArtwork], onLoaded: @escaping @MainActor () -> Void) {
        let desiredList = artworks.map(\.textureKey)
        let desired = Set(desiredList)
        focusedKey = desiredList.first
        pinnedKeys = desired
        for key in desiredList.reversed() {
            if let index = artworkOrder.firstIndex(of: key) {
                artworkOrder.remove(at: index)
                artworkOrder.append(key)
            }
        }
        for (key, task) in loadingTextures where !desired.contains(key) {
            task.cancel()
            loadingTextures.removeValue(forKey: key)
        }
        guard let device else { return }
        for artwork in artworks {
            let key = artwork.textureKey
            guard artworkTextures[key] == nil,
                  loadingTextures[key] == nil,
                  !failedTextures.contains(key) else { continue }
            let loaderDevice = device
            let previous = lastArtworkLoad
            let task = Task { [weak self] in
                await previous?.value
                guard !Task.isCancelled else { return }
                let worker = Task.detached(priority: .utility) {
                    await Self.loadArtwork(artwork, device: loaderDevice)
                }
                let result = await withTaskCancellationHandler {
                    await worker.value
                } onCancel: {
                    worker.cancel()
                }
                guard !Task.isCancelled, let self, self.loadingTextures[key] != nil else { return }
                self.loadingTextures.removeValue(forKey: key)
                switch result {
                case .success(let loaded):
                    self.cacheArtwork(loaded, key: key)
                    SkyRenderMetrics.artworkEvent("texture_ready", id: key)
                case .failure(let error):
                    self.failedTextures.insert(key)
                    Self.logArtworkFailure(key, error: error)
                }
                onLoaded()
            }
            lastArtworkLoad = task
            loadingTextures[key] = task
        }
    }

    // Failed keys belong to this bundled catalog and stay cached for the
    // lifetime of the resource session. A new session can attempt them again.
    nonisolated private static func logArtworkFailure(_ key: String, error: any Error) {
        SkyMetalDiagnostics.logger.error("event=layer_failure layer=artwork resource=\(key, privacy: .public) error=\(SkyMetalDiagnostics.describe(error), privacy: .public)")
        SkyMetalDiagnostics.logger.notice("event=active_backend backend=metal")
    }

    nonisolated private static func loadArtwork(_ artwork: ConstellationArtwork, device: any MTLDevice) async -> Result<ArtworkTexture, any Error> {
        let logger = SkyMetalDiagnostics.logger
        let resource = artwork.texture
        let loader = MTKTextureLoader(device: device)
        let base: [MTKTextureLoader.Option: Any] = [.SRGB: true, .origin: MTKTextureLoader.Origin.topLeft]
        var mipOptions = base
        mipOptions[.generateMipmaps] = true
        do {
            try Task.checkCancellation()
            let rasterURL = artwork.resourceURL
            let source = rasterURL.flatMap { CGImageSourceCreateWithURL($0 as CFURL, nil) }
            let properties = source.flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) } as NSDictionary?
            let format = source.flatMap { CGImageSourceGetType($0) }.map { $0 as String } ?? "unknown"
            let width = properties?[kCGImagePropertyPixelWidth] as? Int ?? 0
            let height = properties?[kCGImagePropertyPixelHeight] as? Int ?? 0
            let model = properties?[kCGImagePropertyColorModel] as? String ?? "unknown"
            let profile = properties?[kCGImagePropertyProfileName] as? String ?? "unspecified"
            let alpha = properties?[kCGImagePropertyHasAlpha] as? Bool ?? false
            logger.notice("event=artwork_source resource=\(resource, privacy: .public) format=\(format, privacy: .public) width=\(width) height=\(height) model=\(model, privacy: .public) profile=\(profile, privacy: .public) alpha=\(alpha)")
            if let compressed = artwork.astcURL, device.supportsFamily(.apple2) {
                do {
                    let texture = try await loader.newTexture(URL: compressed, options: [.SRGB: true])
                    let extent = max(texture.width, texture.height)
                    let supportedASTC = texture.pixelFormat == .astc_4x4_srgb || texture.pixelFormat == .astc_6x6_srgb || texture.pixelFormat == .astc_8x8_srgb
                    guard texture.textureType == .type2D, supportedASTC,
                          extent <= 4096, texture.mipmapLevelCount == Int.bitWidth - extent.leadingZeroBitCount,
                          width == 0 || (width == texture.width && height == texture.height) else {
                        throw SkyRendererError("artwork_astc", "Expected matching ASTC sRGB with complete mipmaps")
                    }
                    logger.notice("event=artwork_loaded resource=\(resource, privacy: .public) strategy=astc mip_levels=\(texture.mipmapLevelCount) bytes=\(texture.allocatedSize)")
                    return .success(ArtworkTexture(texture, premultiplied: artwork.alphaMode == .premultiplied))
                } catch {
                    logger.notice("event=artwork_recovery resource=\(resource, privacy: .public) strategy=astc error=\(SkyMetalDiagnostics.describe(error), privacy: .public)")
                }
            }
            try Task.checkCancellation()
            guard let url = rasterURL, (1...4096).contains(width), (1...4096).contains(height) else {
                throw SkyRendererError("artwork_texture", "Missing raster fallback or exceeds 4096 pixels")
            }
            if model == (kCGImagePropertyColorModelGray as String) || alpha || artwork.alphaMode != nil || artwork.effectiveBlend != .luminance {
                logger.notice("event=artwork_strategy resource=\(resource, privacy: .public) strategy=imageio_rgba8_srgb reason=normalized_color")
            } else {
                do {
                    let texture = try await loader.newTexture(URL: url, options: mipOptions)
                    logger.notice("event=artwork_loaded resource=\(resource, privacy: .public) strategy=url_mipmaps format=\(texture.pixelFormat.rawValue) mip_levels=\(texture.mipmapLevelCount)")
                    return .success(ArtworkTexture(texture))
                } catch {
                    logger.notice("event=artwork_recovery resource=\(resource, privacy: .public) strategy=url_mipmaps error=\(SkyMetalDiagnostics.describe(error), privacy: .public)")
                }
                try Task.checkCancellation()
                do {
                    let texture = try await loader.newTexture(URL: url, options: base)
                    logger.notice("event=artwork_loaded resource=\(resource, privacy: .public) strategy=url_base format=\(texture.pixelFormat.rawValue) mip_levels=1")
                    return .success(ArtworkTexture(texture))
                } catch {
                    logger.notice("event=artwork_recovery resource=\(resource, privacy: .public) strategy=url_base error=\(SkyMetalDiagnostics.describe(error), privacy: .public)")
                }
            }
            try Task.checkCancellation()
            guard let source, let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) else {
                throw SkyRendererError("artwork_imageio", "ImageIO could not decode the resource")
            }
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                          bytesPerRow: image.width * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
                  let data = context.data else {
                throw SkyRendererError("artwork_normalization", "Unable to allocate sRGB RGBA8 context")
            }
            context.setBlendMode(.copy)
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            // CGContext premultiplies encoded sRGB. Convert to linear-light
            // premultiplication before filtering so transparent edges stay clean.
            let hasAlpha = alpha || image.alphaInfo == .premultipliedFirst || image.alphaInfo == .premultipliedLast ||
                image.alphaInfo == .first || image.alphaInfo == .last
            if hasAlpha {
                let count = context.bytesPerRow * image.height
                let bytes = data.bindMemory(to: UInt8.self, capacity: count)
                let table = linearPremultiplication
                for row in 0..<image.height {
                    if row.isMultiple(of: 64) { try Task.checkCancellation() }
                    let start = row * context.bytesPerRow
                    for offset in stride(from: start, to: start + image.width * 4, by: 4) {
                        let a = Int(bytes[offset + 3])
                        guard a < 255 else { continue }
                        for channel in 0..<3 {
                            bytes[offset + channel] = table[a * 256 + Int(bytes[offset + channel])]
                        }
                    }
                }
            }
            try Task.checkCancellation()
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm_srgb, width: image.width, height: image.height, mipmapped: false)
            descriptor.storageMode = .shared
            descriptor.usage = .shaderRead
            guard let texture = device.makeTexture(descriptor: descriptor) else {
                throw SkyRendererError("artwork_upload", "Unable to allocate RGBA8 sRGB texture")
            }
            texture.replace(region: MTLRegionMake2D(0, 0, image.width, image.height), mipmapLevel: 0, withBytes: data, bytesPerRow: context.bytesPerRow)
            texture.label = resource
            logger.notice("event=artwork_loaded resource=\(resource, privacy: .public) strategy=imageio_rgba8_srgb upload=success")
            return .success(await mipmappedArtwork(texture, device: device, resource: resource, premultiplied: hasAlpha))
        } catch { return .failure(error) }
    }

    nonisolated private static let linearPremultiplication: [UInt8] = (0..<65536).map { index in
        let alpha = Double(index / 256) / 255
        guard alpha > 0 else { return 0 }
        let straight = min(1, Double(index % 256) / 255 / alpha)
        let linear = straight <= 0.04045 ? straight / 12.92 : pow((straight + 0.055) / 1.055, 2.4)
        let product = linear * alpha
        let encoded = product <= 0.0031308 ? product * 12.92 : 1.055 * pow(product, 1 / 2.4) - 0.055
        return UInt8((encoded * 255).rounded())
    }

    nonisolated private static func mipmappedArtwork(_ source: any MTLTexture, device: any MTLDevice, resource: String, premultiplied: Bool) async -> ArtworkTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: source.pixelFormat, width: source.width, height: source.height, mipmapped: true)
        descriptor.storageMode = .private
        descriptor.usage = .shaderRead
        guard descriptor.mipmapLevelCount > 1, !Task.isCancelled,
              let texture = device.makeTexture(descriptor: descriptor),
              let command = device.makeCommandQueue()?.makeCommandBuffer(),
              let blit = command.makeBlitCommandEncoder() else {
            SkyMetalDiagnostics.logger.notice("event=artwork_mipmaps resource=\(resource, privacy: .public) result=base_level")
            return ArtworkTexture(source, premultiplied: premultiplied)
        }
        texture.label = resource
        blit.copy(from: source, sourceSlice: 0, sourceLevel: 0, to: texture, destinationSlice: 0, destinationLevel: 0, sliceCount: 1, levelCount: 1)
        blit.generateMipmaps(for: texture)
        blit.endEncoding()
        let success = await withCheckedContinuation { continuation in
            command.addCompletedHandler { buffer in
                if let error = buffer.error { SkyMetalDiagnostics.failure("artwork_mipmaps/\(resource)", error) }
                continuation.resume(returning: buffer.status == .completed)
            }
            command.commit()
        }
        let result = success ? texture : source
        SkyMetalDiagnostics.logger.notice("event=artwork_mipmaps resource=\(resource, privacy: .public) mip_levels=\(result.mipmapLevelCount)")
        return ArtworkTexture(result, premultiplied: premultiplied)
    }

    /// Lazily decodes requested fallback images off the main thread and cancels obsolete requests.
    func requestImages(for artworks: [ConstellationArtwork], onLoaded: @escaping @MainActor () -> Void) {
        let desired = Set(artworks.map(\.imageKey))
        for (key, task) in loadingImages where !desired.contains(key) {
            task.cancel()
            loadingImages.removeValue(forKey: key)
        }
        for artwork in artworks {
            let key = artwork.imageKey
            guard artworkImages.object(forKey: key as NSString) == nil,
                  loadingImages[key] == nil,
                  !failedImages.contains(key) else { continue }
            guard let url = artwork.resourceURL else {
                recordFailure(key, into: &failedImages)
                SkyMetalDiagnostics.logger.error("stage=cpu_artwork resource=\(key, privacy: .public) error=missing_resource")
                continue
            }
            let path = url.path
            let task = Task { [weak self] in
                let image: UIImage? = await Task.detached(priority: .utility) {
                    guard !Task.isCancelled, let raw = UIImage(contentsOfFile: path),
                          let source = raw.cgImage, source.width <= 4096, source.height <= 4096 else { return nil }
                    if artwork.effectiveBlend == .luminance { return Self.transparentArtwork(raw) }
                    return raw.preparingForDisplay() ?? raw
                }.value
                guard !Task.isCancelled, let self, self.loadingImages[key] != nil else { return }
                self.loadingImages.removeValue(forKey: key)
                if let image {
                    let cost = image.cgImage.map { $0.bytesPerRow * $0.height } ?? 0
                    self.artworkImages.setObject(image, forKey: key as NSString, cost: cost)
                    onLoaded()
                } else {
                    self.recordFailure(key, into: &self.failedImages)
                    SkyMetalDiagnostics.logger.error("stage=cpu_artwork resource=\(key, privacy: .public) error=image_decode_failed")
                }
            }
            loadingImages[key] = task
        }
    }

    /// Preserve every source pixel and convert black to transparent coverage once
    /// on the fallback image-loading thread. Premultiplied RGB is retained, so
    /// the Core Graphics fallback also works over a transparent camera preview.
    nonisolated private static func transparentArtwork(_ image: UIImage) -> UIImage? {
        guard let source = image.cgImage, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let width = source.width, height = source.height
        let rowBytes = width * 4
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: rowBytes, space: space, bitmapInfo: bitmapInfo),
              let data = context.data else { return nil }
        context.setBlendMode(.copy)
        context.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))
        let pixels = data.bindMemory(to: UInt8.self, capacity: rowBytes * height)
        for offset in stride(from: 0, to: rowBytes * height, by: 4) {
            pixels[offset + 3] = max(pixels[offset], max(pixels[offset + 1], pixels[offset + 2]))
        }
        guard let masked = context.makeImage() else { return nil }
        return UIImage(cgImage: masked, scale: image.scale, orientation: image.imageOrientation)
    }

    func cancelArtworkLoads() {
        focusedKey = nil
        for task in loadingTextures.values { task.cancel() }
        loadingTextures.removeAll()
        for task in loadingImages.values { task.cancel() }
        loadingImages.removeAll()
    }

    private func recordFailure(_ key: String, into set: inout Set<String>) {
        if set.count >= Self.maxFailedTextures { set.removeAll(keepingCapacity: true) }
        set.insert(key)
    }
    struct CatalogBuffers {
        var stars: (any MTLBuffer)?
        var lines: (any MTLBuffer)?
        var endpoints: (any MTLBuffer)?
        var boundaries: (any MTLBuffer)?
        var boundaryVertexCount = 0
        var endpointCount = 0
        var artwork: [ArtworkBuffer] = []
        var focusIndices: (any MTLBuffer)?
        var focusRanges: [ConstellationID: Range<Int>] = [:]
    }

    lazy var device: (any MTLDevice)? = {
        guard let device = MTLCreateSystemDefaultDevice() else {
            SkyMetalDiagnostics.logger.error("stage=device status=unavailable")
            return nil
        }
        SkyMetalDiagnostics.logger.notice("stage=device status=available name=\(device.name, privacy: .public) apple7=\(device.supportsFamily(.apple7))")
        return device
    }()
    struct Landscape {
        let meadow: any MTLTexture
        let ridge: any MTLTexture
    }
    private(set) var landscape: Landscape?
    private var requestedLandscape = false

    // The analytic ground remains available while the two immutable maps load.
    func requestLandscape(onLoaded: @escaping @MainActor () -> Void) {
        guard !requestedLandscape, let device else { return }
        requestedLandscape = true
        Task { [weak self] in
            do {
                let maps = try await Self.loadLandscape(device: device)
                self?.landscape = maps
                onLoaded()
            } catch {
                SkyMetalDiagnostics.failure("landscape/analytic_ground", error)
            }
        }
    }

    nonisolated private static func loadLandscape(device: any MTLDevice) async throws -> sending Landscape {
        let loader = MTKTextureLoader(device: device)
        func load(_ name: String, width: Int, height: Int) async throws -> any MTLTexture {
            guard let url = Bundle.main.url(forResource: name, withExtension: "ktx") else {
                throw SkyRendererError("landscape", "Missing " + name)
            }
            let texture = try await loader.newTexture(URL: url, options: [.SRGB: false])
            guard texture.pixelFormat == .astc_6x6_ldr, texture.width == width,
                  texture.height == height, texture.mipmapLevelCount == Int.bitWidth - width.leadingZeroBitCount else {
                throw SkyRendererError("landscape", "Invalid texture " + name)
            }
            texture.label = name
            return texture
        }
        return try await Landscape(meadow: load("meadow", width: 1024, height: 1024),
                                     ridge: load("ridge", width: 4096, height: 256))
    }

    lazy var milkyWayTexture: (any MTLTexture)? = {
        guard let device = self.device else { return nil }
        let loader = MTKTextureLoader(device: device)
        let supportsASTC = device.supportsFamily(.apple2)
        let logger = SkyMetalDiagnostics.logger

        func load(_ ext: String, mipmaps: Bool) -> (any MTLTexture)? {
            guard let url = Bundle.main.url(forResource: "milkyway", withExtension: ext) else {
                logger.error("stage=background_texture error=missing_resource extension=\(ext, privacy: .public)")
                return nil
            }
            // The KTX already contains its complete linear-light mip chain.
            // Only the compatibility PNG requires mip generation at upload.
            var options: [MTKTextureLoader.Option: Any] = [.SRGB: true]
            if ext == "png" {
                options[.origin] = MTKTextureLoader.Origin.topLeft
                options[.generateMipmaps] = mipmaps
            }
            do {
                let texture = try loader.newTexture(URL: url, options: options)
                let format = texture.pixelFormat
                let compatible = ext == "ktx" ? format == .astc_4x4_srgb :
                    (format == .rgba8Unorm_srgb || format == .bgra8Unorm_srgb)
                guard compatible, texture.width == 4096, texture.height == 2048,
                      texture.mipmapLevelCount == (mipmaps ? 13 : 1) else {
                    throw SkyRendererError("background_texture", "Unexpected texture format=\(format.rawValue) size=\(texture.width)x\(texture.height) levels=\(texture.mipmapLevelCount)")
                }
                texture.label = "Milky Way • NASA SVS 4851"
                logger.notice("stage=background_texture status=ready source=\(ext, privacy: .public) astc_supported=\(supportsASTC) format=\(format.rawValue) width=\(texture.width) height=\(texture.height) mip_levels=\(texture.mipmapLevelCount) allocated_bytes=\(texture.allocatedSize)")
                return texture
            } catch {
                SkyMetalDiagnostics.failure("background_texture/\(ext)", error)
                return nil
            }
        }
        if supportsASTC, let texture = load("ktx", mipmaps: true) { return texture }
        if let texture = load("png", mipmaps: true) ?? load("png", mipmaps: false) { return texture }
        logger.error("event=layer_failure layer=milky_way recovery=black_texture backend=metal")
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 1, height: 1, mipmapped: false)
        guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        var black: UInt32 = 0
        texture.replace(region: MTLRegionMake2D(0,0,1,1), mipmapLevel: 0, withBytes: &black, bytesPerRow: 4)
        return texture
    }()
    private var format: MTLPixelFormat?
    private var pipelines: Pipelines?
    private var catalogID: UUID?
    private var buffers = CatalogBuffers()
    private var deepSkyID: UUID?
    private var deepSkyBuffer: (any MTLBuffer)?
    let artworkImages: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 24
        cache.totalCostLimit = 72 * 1024 * 1024
        return cache
    }()

    func prepare(format: MTLPixelFormat) throws -> Pipelines {
        if let pipelines, self.format == format { return pipelines }
        guard let device else { throw SkyRendererError("device", "MTLCreateSystemDefaultDevice returned nil") }
        guard let queue = device.makeCommandQueue() else { throw SkyRendererError("command_queue", "makeCommandQueue returned nil") }
        queue.label = "SkyExplorer rendering"
        guard let shader = Bundle.main.url(forResource: "SkyShaders", withExtension: "metal.txt") else {
            throw SkyRendererError("shader_resource", "SkyShaders.metal.txt missing from application bundle")
        }
        let source: String
        do { source = try String(contentsOf: shader, encoding: .utf8) }
        catch { throw SkyRendererError("shader_resource", shader.lastPathComponent, underlying: error) }
        SkyMetalDiagnostics.logger.notice("stage=shader_resource status=loaded name=\(shader.lastPathComponent, privacy: .public) bytes=\(source.utf8.count)")
        let options = MTLCompileOptions()
        // MSL 3.0 is available from iOS 16, and all shaders use its supported features.
        options.languageVersion = .version3_0
        let library: any MTLLibrary
        do { library = try device.makeLibrary(source: source, options: options) }
        catch { throw SkyRendererError("shader_compilation", "MSL 3.0 runtime library", underlying: error) }
        SkyMetalDiagnostics.logger.notice("stage=shader_compilation status=success msl=3.0 functions=\(library.functionNames.sorted().joined(separator: ","), privacy: .public)")
        func pipeline(_ vertex: String, _ fragment: String, blending: Bool = true, premultiplied: Bool = false, additive: Bool = false) throws -> any MTLRenderPipelineState {
            let name = "\(vertex)/\(fragment)"
            guard let vertexFunction = library.makeFunction(name: vertex), vertexFunction.functionType == .vertex else {
                throw SkyRendererError("shader_function", "Missing or invalid vertex function \(vertex)")
            }
            guard let fragmentFunction = library.makeFunction(name: fragment), fragmentFunction.functionType == .fragment else {
                throw SkyRendererError("shader_function", "Missing or invalid fragment function \(fragment)")
            }
            SkyMetalDiagnostics.logger.notice("stage=shader_function status=found pair=\(name, privacy: .public)")
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.label = name
            descriptor.vertexFunction = vertexFunction
            descriptor.fragmentFunction = fragmentFunction
            let attachment = descriptor.colorAttachments[0]
            attachment?.pixelFormat = format
            if blending {
                attachment?.isBlendingEnabled = true
                attachment?.sourceRGBBlendFactor = premultiplied ? .one : .sourceAlpha
                attachment?.destinationRGBBlendFactor = additive ? .one : .oneMinusSourceAlpha
                attachment?.sourceAlphaBlendFactor = .one
                attachment?.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            }
            do {
                let state = try device.makeRenderPipelineState(descriptor: descriptor)
                SkyMetalDiagnostics.logger.notice("stage=pipeline status=ready pair=\(name, privacy: .public) pixel_format=\(format.rawValue) blending=\(blending)")
                return state
            } catch { throw SkyRendererError("pipeline", "\(name) pixel_format=\(format.rawValue) blending=\(blending)", underlying: error) }
        }
        func recoverablePipeline(_ vertex: String, _ fragment: String, recovery: String, additive: Bool = false, premultiplied: Bool = false) -> (any MTLRenderPipelineState)? {
            do { return try pipeline(vertex, fragment, premultiplied: premultiplied, additive: additive) }
            catch {
                SkyMetalDiagnostics.failure("pipeline", SkyRendererError("pipeline", "recovery=\(recovery)", underlying: error))
                return nil
            }
        }
        let result = try Pipelines(queue: queue,
            background: pipeline("skyBackgroundVertex", "skyBackgroundFragment", blending: false),
            ground: pipeline("skyGroundVertex", "skyGroundFragment", premultiplied: true),
            landscape: recoverablePipeline("skyGroundVertex", "skyLandscapeFragment", recovery: "analytic_ground", premultiplied: true),
            stars: pipeline("skyStarVertex", "skyStarFragment", premultiplied: true),
            deepSky: recoverablePipeline("skyDeepSkyVertex", "skyDeepSkyFragment", recovery: "cpu_dso_markers"),
            lines: recoverablePipeline("skyLineVertex", "skyLineFragment", recovery: "skip_lines"),
            artwork: recoverablePipeline("skyArtworkVertex", "skyArtworkFragment", recovery: "skip_artwork"),
            additiveArtwork: recoverablePipeline("skyArtworkVertex", "skyArtworkFragment", recovery: "skip_additive_artwork", additive: true),
            solar: recoverablePipeline("skySolarVertex", "skySolarFragment", recovery: "cpu_solar_discs"),
            sparkles: recoverablePipeline("skySparkleVertex", "skySparkleFragment", recovery: "decorative_sparkles_unavailable"))
        self.format = format
        pipelines = result
        return result
    }

    func buffer(for catalog: DeepSkyRenderCatalog?) -> (any MTLBuffer)? {
        guard let catalog else { deepSkyID = nil; deepSkyBuffer = nil; return nil }
        if deepSkyID == catalog.identity { return deepSkyBuffer }
        deepSkyBuffer = catalog.vertices.withUnsafeBytes { bytes in
            guard let address = bytes.baseAddress, !bytes.isEmpty else { return nil }
            return device?.makeBuffer(bytes: address, length: bytes.count, options: .storageModeShared)
        }
        deepSkyID = catalog.identity
        if let deepSkyBuffer {
            deepSkyBuffer.label = "Deep-sky catalog"
            SkyMetalDiagnostics.logger.notice("stage=catalog_buffers status=ready layer=deep_sky records=\(catalog.vertices.count) bytes=\(deepSkyBuffer.length)")
        } else if !catalog.vertices.isEmpty {
            SkyMetalDiagnostics.logger.error("stage=catalog_buffers status=allocation_failed layer=deep_sky records=\(catalog.vertices.count) recovery=cpu_dso_markers")
        }
        return deepSkyBuffer
    }

    func buffers(for catalog: SkyRenderCatalog?) throws -> CatalogBuffers {
        guard let catalog else { return CatalogBuffers() }
        if catalogID == catalog.identity { return buffers }
        guard let device else { throw SkyRendererError("catalog_buffers", "Metal device unavailable") }
        func makeBuffer<T>(_ values: [T], label: String) throws -> (any MTLBuffer)? {
            guard !values.isEmpty else { return nil }
            return try values.withUnsafeBytes { bytes in
                guard let address = bytes.baseAddress, let buffer = device.makeBuffer(bytes: address, length: bytes.count, options: .storageModeShared) else {
                    throw SkyRendererError("catalog_buffers", "allocation failed layer=\(label) bytes=\(bytes.count) records=\(values.count)")
                }
                buffer.label = label
                return buffer
            }
        }
        let endpoints = catalog.constellations.endpointIndices.sorted().map { catalog.vertices[$0] }
        let boundaryVertices = catalog.constellations.objects.flatMap(\.boundaryVertices)
        let artwork = catalog.artworkMeshes.compactMap { mesh -> ArtworkBuffer? in
            do {
                guard let buffer = try makeBuffer(mesh.vertices, label: "artwork/\(mesh.artwork.texture)") else { return nil }
                return ArtworkBuffer(geometry: mesh, buffer: buffer)
            } catch {
                SkyMetalDiagnostics.failure("catalog_buffers", SkyRendererError("catalog_buffers", "recovery=skip_artwork", underlying: error))
                return nil
            }
        }
        var ranges: [ConstellationID: Range<Int>] = [:]
        var focusIndices: [UInt32] = []
        for item in catalog.constellations.objects {
            let start = focusIndices.count
            focusIndices.append(contentsOf: Set(item.starIndices + item.artworkStarIndices).sorted().map(UInt32.init))
            ranges[item.definition.id] = start..<focusIndices.count
        }
        let focusBuffer: (any MTLBuffer)?
        do { focusBuffer = try makeBuffer(focusIndices, label: "constellation_focus_stars") }
        catch {
            SkyMetalDiagnostics.failure("focus_indices", error)
            focusBuffer = nil
        }
        func layerBuffer<T>(_ values: [T], label: String) -> (any MTLBuffer)? {
            do { return try makeBuffer(values, label: label) }
            catch {
                SkyMetalDiagnostics.failure("catalog_buffers", SkyRendererError("catalog_buffers", "layer=\(label) recovery=skip_layer", underlying: error))
                return nil
            }
        }
        let result = CatalogBuffers(stars: layerBuffer(catalog.vertices, label: "stars"), lines: layerBuffer(catalog.constellationVertices, label: "constellation_lines"), endpoints: layerBuffer(endpoints, label: "constellation_endpoints"), boundaries: layerBuffer(boundaryVertices, label: "constellation_boundaries"), boundaryVertexCount: boundaryVertices.count, endpointCount: endpoints.count, artwork: artwork, focusIndices: focusBuffer, focusRanges: ranges)
        SkyMetalDiagnostics.logger.notice("stage=catalog_buffers status=ready stars=\(catalog.vertices.count) line_vertices=\(catalog.constellationVertices.count) endpoints=\(endpoints.count) boundaries=\(boundaryVertices.count) artwork_gpu=\(artwork.count)/\(catalog.artworkMeshes.count)")
        catalogID = catalog.identity
        buffers = result
        return result
    }
}
