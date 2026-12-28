import UIKit
import simd
import AstronomyEngine

/// A single transparent drawing surface for a bounded set of bright-star labels and cardinal directions.
@MainActor
final class SkyAnnotationsView: UIView {
    private var input = SkyRenderInput()
    private var camera = SkyCamera()
    private var tracking = false
    private var interpolateSolar = true
    var drawsStars = false
    private var fallbackMap: UIImage?
    private var requestedMap = false
    #if DEBUG
    private var horizonMetrics = SkyRenderMetrics.Horizon()
    #endif
    var rendersSolarDiscs = false
    var activeArtworks = ArtworkDisplayList()
    private var occupied = LabelOccupancyGrid()
    private var starCandidates = SkyVisibilityCache()
    private var deepSkyCandidates = SkyVisibilityCache()
    private var fallbackCandidates = SkyVisibilityCache()
    private var previousPlacements: [String: Int] = [:]
    private var currentPlacements: [String: Int] = [:]
    private var solarSnapshot: [SolarRenderObject]?
    private var frameTimestamp: TimeInterval = 0
    private var cinematicFocus = CinematicFocusFrame()
    var rendersDeepSkyMarkers = false
    private var constellationLabels: [(ConstellationID, CGRect)] = []
    private var dynamicMarkerHit: CGRect?
    private var meteorHits: [(ObservationTarget,CGRect)] = []
    func dynamicObject(at point: CGPoint) -> Bool { dynamicMarkerHit?.contains(point) == true }
    func meteorObject(at point: CGPoint) -> ObservationTarget? { meteorHits.first { $0.1.contains(point) }?.0 }
    private var deepSkyLabels: [(DeepSkyObject, CGRect)] = []
    func deepSkyObject(at point: CGPoint) -> DeepSkyObject? { deepSkyLabels.first { $0.1.contains(point) }?.0 }
    private var solarLabels: [(SolarSystemBody, CGRect)] = []
    func solarLabel(at point: CGPoint) -> SolarSystemBody? { solarLabels.first { $0.1.contains(point) }?.0 }
    private let imageCache: NSCache<NSString, UIImage>
    var onInvalidated: (() -> Void)?

    private var cachedLabelFont: UIFont?
    private var cachedConstellationFont: UIFont?
    private var cachedAttributes: CachedAttributes?
    private let measurementCache: NSCache<NSString, NSValue> = {
        let cache = NSCache<NSString, NSValue>()
        cache.countLimit = 1024
        return cache
    }()

    private struct CachedAttributes {
        let cardinal: [NSAttributedString.Key: Any]
        let solar: [NSAttributedString.Key: Any]
        let selectedSolar: [NSAttributedString.Key: Any]
        let star: [NSAttributedString.Key: Any]
        let selectedStar: [NSAttributedString.Key: Any]
        let constellation: [NSAttributedString.Key: Any]
        let selectedConstellation: [NSAttributedString.Key: Any]
        let focusedConstellation: [NSAttributedString.Key: Any]
    }

    func constellationLabel(at point: CGPoint) -> ConstellationID? { constellationLabels.first { $0.1.contains(point) }?.0 }

    convenience override init(frame: CGRect) {
        let fallbackCache = NSCache<NSString, UIImage>()
        fallbackCache.countLimit = 24
        fallbackCache.totalCostLimit = 72 * 1024 * 1024
        self.init(frame: frame, imageCache: fallbackCache)
    }

    init(frame: CGRect, imageCache: NSCache<NSString, UIImage>) {
        self.imageCache = imageCache
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        contentMode = .redraw
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (view: Self, _) in
            view.invalidateCaches()
        }
    }

    required init?(coder: NSCoder) { nil }

    private func invalidateCaches() {
        cachedLabelFont = nil
        cachedConstellationFont = nil
        cachedAttributes = nil
        measurementCache.removeAllObjects()
        onInvalidated?()
    }

    private func styleCache() -> (labelFont: UIFont, constellationFont: UIFont, attributes: CachedAttributes) {
        if let labelFont = cachedLabelFont, let constellationFont = cachedConstellationFont, let attributes = cachedAttributes {
            return (labelFont, constellationFont, attributes)
        }
        let labelFont = UIFontMetrics(forTextStyle: .caption2).scaledFont(for: .systemFont(ofSize: 11, weight: .medium))
        let constellationFont = UIFontMetrics(forTextStyle: .caption1).scaledFont(for: .systemFont(ofSize: 13, weight: .semibold))
        let shadow3 = NSShadow()
        shadow3.shadowColor = UIColor.black
        shadow3.shadowBlurRadius = 3
        shadow3.shadowOffset = CGSize(width: 0, height: 1)
        let shadow4 = NSShadow()
        shadow4.shadowColor = UIColor.black
        shadow4.shadowBlurRadius = 4
        let attributes = CachedAttributes(
            cardinal: [.font: labelFont, .foregroundColor: UIColor(red: 0.44, green: 0.68, blue: 0.82, alpha: 0.9)],
            solar: [.font: labelFont, .foregroundColor: UIColor(red: 0.98, green: 0.9, blue: 0.72, alpha: 0.92), .shadow: shadow4],
            selectedSolar: [.font: labelFont, .foregroundColor: UIColor.white, .shadow: shadow4],
            star: [.font: labelFont, .foregroundColor: UIColor(red: 0.87, green: 0.92, blue: 1, alpha: 0.97), .shadow: shadow3],
            selectedStar: [.font: labelFont, .foregroundColor: UIColor.white, .shadow: shadow3],
            constellation: [.font: constellationFont, .foregroundColor: UIColor(red: 0.65, green: 0.78, blue: 0.95, alpha: 0.88), .shadow: shadow4],
            selectedConstellation: [.font: constellationFont, .foregroundColor: UIColor(red: 0.94, green: 0.97, blue: 1, alpha: 1), .shadow: shadow4],
            focusedConstellation: [.font: constellationFont, .foregroundColor: UIColor(red: 220/255, green: 235/255, blue: 1, alpha: 1), .shadow: shadow4]
        )
        cachedLabelFont = labelFont
        cachedConstellationFont = constellationFont
        cachedAttributes = attributes
        return (labelFont, constellationFont, attributes)
    }

    private func measureText(_ text: String, styleKey: String, attributes: [NSAttributedString.Key: Any]) -> CGSize {
        let key = "\(styleKey):\(text)" as NSString
        if let cached = measurementCache.object(forKey: key) {
            return cached.cgSizeValue
        }
        let size = (text as NSString).size(withAttributes: attributes)
        measurementCache.setObject(NSValue(cgSize: size), forKey: key)
        return size
    }

    func update(input: SkyRenderInput, camera: SkyCamera, tracking: Bool, interpolateSolar: Bool = true, solarSnapshot: [SolarRenderObject]? = nil, timestamp: TimeInterval = CACurrentMediaTime(), focus: CinematicFocusFrame = CinematicFocusFrame()) {
        self.input = input
        if drawsStars && input.milkyWay && !input.cameraMode && !requestedMap {
            requestedMap = true
            Task { [weak self] in
                let map = await Task.detached(priority: .utility) {
                    guard let url = Bundle.main.url(forResource: "milkyway", withExtension: "png"),
                          let image = UIImage(contentsOfFile: url.path) else { return nil as UIImage? }
                    return image.preparingForDisplay()
                }.value
                self?.fallbackMap = map
                self?.onInvalidated?()
            }
        }
        self.camera = camera
        self.tracking = tracking
        self.interpolateSolar = interpolateSolar
        self.solarSnapshot = solarSnapshot
        frameTimestamp = timestamp
        cinematicFocus = focus
        if bounds.width > 0, bounds.height > 0 { setNeedsDisplay() }
    }

    override func draw(_ rect: CGRect) {
        guard bounds.width > 0, bounds.height > 0, let context = UIGraphicsGetCurrentContext() else { return }
        let aspect = Float(bounds.width / bounds.height)
        let safeBounds = bounds.insetBy(dx: 8, dy: 105)
        let timing = SkyRenderMetrics.begin()
        defer {
            SkyRenderMetrics.annotations(start: timing, candidates: starCandidates.indices.count + deepSkyCandidates.indices.count,
                                         hits: starCandidates.hits + deepSkyCandidates.hits, invalidations: starCandidates.invalidations + deepSkyCandidates.invalidations)
        }
        occupied.reset(size: bounds.size)
        swap(&previousPlacements, &currentPlacements)
        currentPlacements.removeAll(keepingCapacity: true)
        constellationLabels.removeAll(keepingCapacity: true)
        solarLabels.removeAll(keepingCapacity: true)
        deepSkyLabels.removeAll(keepingCapacity: true)
        dynamicMarkerHit = nil; meteorHits.removeAll(keepingCapacity: true)
        let style = styleCache()
        let attrs = style.attributes
        if drawsStars {
            let plane = SkyGroundProjection(camera: camera, aspect: aspect, showsBelow: input.showsBelow)
            #if DEBUG
            horizonMetrics.record(input: input, camera: camera, plane: plane, viewport: bounds.size,
                                  milkyWay: input.milkyWay && fallbackMap != nil && !input.cameraMode,
                                  landscape: false, starBuffer: input.catalog != nil,
                                  deepSkySubmitted: 0, solar: input.solarSystem?.objects ?? [],
                                  artwork: activeArtworks.count, cpu: true)
            #endif
            context.saveGState()
            if input.showsBelow || plane.skyStrip != nil {
                if !input.showsBelow { clip(context: context, strip: plane.skyStrip) }
                drawRealSky(context: context, aspect: aspect, plane: plane)
                drawConstellationResources(context: context, aspect: aspect)
                drawFallbackDiscs(context: context, aspect: aspect)
            }
            context.restoreGState()
            if !input.cameraMode { drawGround(context: context, plane: plane) }
            if input.showsHorizon { drawHorizon(context: context, plane: plane) }
        }
        let fovText = String(format: "%.1f°", camera.verticalFieldOfViewDegrees)
        (fovText as NSString).draw(at: CGPoint(x: bounds.midX-22, y: bounds.height-110), withAttributes: attrs.cardinal)
        let cardinals: [(SIMD3<Float>, String)] = [
            (SIMD3(0, 0, -1), String(localized: "North")),
            (SIMD3(1, 0, 0), String(localized: "East")),
            (SIMD3(0, 0, 1), String(localized: "South")),
            (SIMD3(-1, 0, 0), String(localized: "West"))
        ]
        drawGrid(context: context, aspect: aspect)
        if input.showsCardinals {
            for (direction, text) in cardinals {
                guard let point = point(for: direction, aspect: aspect) else { continue }
                let size = measureText(text, styleKey: "c", attributes: attrs.cardinal)
                let labelRect = CGRect(x: point.x - size.width / 2, y: point.y + 11, width: size.width, height: size.height)
                guard safeBounds.contains(labelRect) else { continue }
                (text as NSString).draw(in: labelRect, withAttributes: attrs.cardinal)
                occupied.append(labelRect.insetBy(dx: -5, dy: -4))
            }
        }

        drawSolarSystem(context: context, aspect: aspect, safeBounds: safeBounds, attrs: attrs, occupied: &occupied)
        if let profile = input.opticalProfile {
            let radius = CGFloat(tan(Float(profile.trueFOV) * .pi / 360) / camera.tangentHalfFOV) * bounds.height / 2
            context.setStrokeColor(UIColor.systemGreen.withAlphaComponent(0.8).cgColor)
            context.setLineWidth(1)
            context.strokeEllipse(in: CGRect(x: bounds.midX-radius, y: bounds.midY-radius, width: 2*radius, height: 2*radius))
        }
        drawDeepSky(context: context, aspect: aspect, safeBounds: safeBounds, attrs: attrs, selectedOnly: true)
        // Ordinary DSO labels have the lowest priority. Selected targets, planets,
        // constellation names and bright-star labels reserve their space first.
        defer { drawDeepSky(context: context, aspect: aspect, safeBounds: safeBounds, attrs: attrs, selectedOnly: false) }
        for target in input.meteorTargets where input.showsMeteors {
            guard let coordinate = target.coordinate else { continue }
            let direction = input.equatorialToWorld * SIMD3<Float>(CoordinateConverter.equatorialVector(coordinate))
            guard input.showsBelow || direction.y >= 0, let p = point(for: direction, aspect: aspect) else { continue }
            context.setStrokeColor(UIColor.systemPurple.cgColor)
            context.strokeEllipse(in: CGRect(x: p.x-7, y: p.y-7, width: 14, height: 14))
            meteorHits.append((target, CGRect(x:p.x-12,y:p.y-12,width:24,height:24)))
            if input.showsLabels { drawLabel(target.name, point: p, styleKey: "meteor", attributes: attrs.star, safeBounds: safeBounds, occupied: &occupied) }
        }
        if let marker = input.dynamicMarker, (input.showsBelow || marker.direction.y >= 0), let p = point(for: marker.direction, aspect: aspect) {
            context.setStrokeColor(UIColor.systemOrange.cgColor)
            context.stroke(CGRect(x: p.x-6, y: p.y-6, width: 12, height: 12))
            dynamicMarkerHit = CGRect(x:p.x-12,y:p.y-12,width:24,height:24)
            drawLabel(marker.name, point: p, styleKey: "dynamic", attributes: attrs.selectedStar, safeBounds: safeBounds, occupied: &occupied)
        }
        if tracking { drawTracking(context: context) }
        guard let catalog = input.catalog else { return }
        if let selectedID = input.selectedStarID, let index = catalog.starIndices[selectedID] {
            let position = catalog.vertices[index].positionAndMagnitude
            let direction = input.equatorialToWorld * SIMD3(position.x, position.y, position.z)
            if (input.showsBelow || direction.y >= 0), let point = point(for: direction, aspect: aspect) {
                context.setStrokeColor(UIColor(red: 1, green: 0.835, blue: 0.54, alpha: 0.95).cgColor)
                context.setLineWidth(1.5)
                context.strokeEllipse(in: CGRect(x: point.x - 13, y: point.y - 13, width: 26, height: 26))
                drawLabel(catalog.stars[index].displayName, point: CGPoint(x: point.x + 7, y: point.y), styleKey: "ss", attributes: attrs.selectedStar, safeBounds: safeBounds, occupied: &occupied)
            }
        }

        drawConstellationLabels(catalog: catalog, context: context, aspect: aspect, safeBounds: safeBounds, attrs: attrs, occupied: &occupied)
        guard input.showsLabels, input.showsStars else { return }
        let labelCap = 2.5 + max(0, 65 - camera.verticalFieldOfViewDegrees)/25
        let labelLimit = Double(min(input.effectiveMagnitude(camera: camera, below: input.showsBelow), labelCap))
        let upperLimit = Double(input.effectiveMagnitude(camera: camera))
        let cap = SkyVisibilityCap(input: input, camera: camera, size: bounds.size, padding: 16)
        starCandidates.update(identity: catalog.identity, cap: cap, index: catalog.spatialIndex, timestamp: frameTimestamp, sparseIndices: catalog.labelIndices, vertices: catalog.vertices)
        for candidate in starCandidates.indices {
            let index = Int(candidate)
            let star = catalog.stars[index]
            if star.magnitude > labelLimit { break }
            guard star.id != input.selectedStarID, let name = star.name else { continue }
            let vertex = catalog.vertices[index].positionAndMagnitude
            let direction = input.equatorialToWorld * SIMD3(vertex.x, vertex.y, vertex.z)
            guard direction.y < 0 || star.magnitude <= upperLimit else { continue }
            guard input.showsBelow || direction.y >= 0, let point = point(for: direction, aspect: aspect) else { continue }
            drawLabel(name, point: point, styleKey: "s", identity: star.id, attributes: attrs.star, safeBounds: safeBounds, occupied: &occupied)
        }
    }

    private func drawGrid(context: CGContext, aspect: Float) {
        var horizontalInput = input
        horizontalInput.equatorialToWorld = matrix_identity_float3x3
        func lines(_ vertices: [SIMD4<Float>], state: SkyRenderInput, color: UIColor) {
            context.setStrokeColor(color.cgColor); context.setLineWidth(0.6)
            context.beginPath()
            for index in stride(from: 0, to: vertices.count, by: 2) {
                guard let (a,b) = ConstellationRenderer.project(vertices[index], vertices[index+1], input: state, camera: camera, aspect: aspect) else { continue }
                context.move(to: CGPoint(x: CGFloat(a.x+1)*bounds.width/2, y: CGFloat(1-a.y)*bounds.height/2))
                context.addLine(to: CGPoint(x: CGFloat(b.x+1)*bounds.width/2, y: CGFloat(1-b.y)*bounds.height/2))
            }
            context.strokePath()
        }
        if input.equatorialGrid { lines(SkyCoordinateGrid.equatorial, state: input, color: UIColor.systemBlue.withAlphaComponent(0.45)) }
        if input.horizontalGrid { lines(SkyCoordinateGrid.horizontal, state: horizontalInput, color: UIColor.systemTeal.withAlphaComponent(0.45)) }
        if input.ecliptic { lines(SkyCoordinateGrid.ecliptic, state: input, color: UIColor.systemOrange.withAlphaComponent(0.8)) }
        if input.celestialEquator { lines(SkyCoordinateGrid.equator, state: input, color: UIColor.systemBlue.withAlphaComponent(0.8)) }
        if input.meridian { lines(SkyCoordinateGrid.meridian, state: horizontalInput, color: UIColor.systemGreen.withAlphaComponent(0.8)) }
        if input.dynamicTrail.count > 1 {
            let vertices = zip(input.dynamicTrail,input.dynamicTrail.dropFirst()).flatMap { pair in
                [SIMD4(pair.0.x,pair.0.y,pair.0.z,0),SIMD4(pair.1.x,pair.1.y,pair.1.z,0)]
            }
            lines(vertices,state:horizontalInput,color:UIColor.systemOrange.withAlphaComponent(0.7))
        }
    }

    private func drawDeepSky(context: CGContext, aspect: Float, safeBounds: CGRect, attrs: CachedAttributes, selectedOnly: Bool) {
        func draw(_ object: DeepSkyObject, direction: SIMD3<Float>, selected: Bool) {
            guard input.showsBelow || direction.y >= 0, let p = point(for: direction, aspect: aspect), safeBounds.contains(p) else { return }
            let marker = CGRect(x: p.x - 5, y: p.y - 5, width: 10, height: 10)
            if selected || !rendersDeepSkyMarkers {
                let tint = SkyVisualStyle.deepSkyTint
                let color = selected
                    ? UIColor(red: 0.85, green: 0.91, blue: 1, alpha: 0.95)
                    : UIColor(red: CGFloat(tint.x), green: CGFloat(tint.y), blue: CGFloat(tint.z),
                              alpha: CGFloat(SkyVisualStyle.deepSkyOpacity(fov: camera.verticalFieldOfViewDegrees)))
                context.setStrokeColor(color.cgColor)
                context.setLineWidth(selected ? 2 : 1)
                context.strokeEllipse(in: marker)
            }
            deepSkyLabels.append((object, marker.insetBy(dx: -6, dy: -6)))
            if input.showsLabels || selected {
                drawLabel(object.messier.map { "M \($0)" } ?? object.id, point: CGPoint(x: p.x + 5, y: p.y), styleKey: "ds", identity: object.id, attributes: attrs.star, safeBounds: safeBounds, occupied: &occupied)
            }
        }
        if selectedOnly {
            if let selected = input.selectedDeepSky, let coordinate = selected.coordinate {
                draw(selected, direction: input.equatorialToWorld * SIMD3<Float>(CoordinateConverter.equatorialVector(coordinate)), selected: true)
            }
            return
        }
        guard input.showsDeepSky, let catalog = input.deepSkyCatalog else { return }
        let cap = SkyVisibilityCap(input: input, camera: camera, size: bounds.size, padding: 16)
        deepSkyCandidates.update(identity: catalog.identity, cap: cap, index: catalog.spatialIndex, timestamp: frameTimestamp)
        let upperMagnitude = Double(input.effectiveMagnitude(camera: camera)) + 2
        let lowerMagnitude = Double(input.effectiveMagnitude(camera: camera, below: true)) + 2
        for candidate in deepSkyCandidates.indices {
            let index = Int(candidate)
            let object = catalog.objects[index]
            let vertex = catalog.vertices[index].positionAndMagnitude
            let direction = input.equatorialToWorld * SIMD3(vertex.x,vertex.y,vertex.z)
            let magnitude = direction.y < 0 ? lowerMagnitude : upperMagnitude
            guard object.id != input.selectedDeepSky?.id, object.magnitude.map({ $0 <= magnitude }) ?? (object.messier != nil && camera.verticalFieldOfViewDegrees < 20) else { continue }
            draw(object, direction: direction, selected: false)
        }
    }

    private func drawSolarSystem(context: CGContext, aspect: Float, safeBounds: CGRect, attrs: CachedAttributes, occupied: inout LabelOccupancyGrid) {
        guard let solar = input.solarSystem else { return }
        for object in (solarSnapshot ?? (drawsStars || !interpolateSolar ? solar.objects : solar.displayObjects)) where SolarSystemRenderer.visible(object,input:input) {
            guard let p = point(for:object.direction,aspect:aspect) else { continue }
            let radius = CGFloat(SolarSystemRenderer.radiusPoints(object:object,camera:camera,height:Float(bounds.height)))
            if !rendersSolarDiscs && !drawsStars {
                context.saveGState()
                if !input.showsBelow {
                    let plane = SkyGroundProjection(camera: camera, aspect: aspect, showsBelow: false)
                    clip(context: context, strip: plane.skyStrip)
                }
                drawSolarDisc(object,at:p,radius:radius,context:context)
                context.restoreGState()
            }
            guard input.showsBelow || object.direction.y >= 0 else { continue }
            let selected = object.body == input.selectedSolarBody
            if selected {
                let r = max(13,radius + 5)
                context.setStrokeColor(UIColor(red:1,green:0.835,blue:0.54,alpha:0.9).cgColor)
                context.setLineWidth(1.3); context.strokeEllipse(in:CGRect(x:p.x-r,y:p.y-r,width:2*r,height:2*r))
            }
            guard selected || input.showsSolarLabels else { continue }
            let name = object.body.localizedName
            let labelAttrs = selected ? attrs.selectedSolar : attrs.solar
            let size = measureText(name, styleKey: selected ? "ps" : "p", attributes: labelAttrs)
            let rect = CGRect(x:p.x+min(radius,80)+7,y:p.y-size.height/2,width:size.width,height:size.height)
            guard safeBounds.contains(rect), !occupied.intersects(rect) else { continue }
            (name as NSString).draw(in:rect,withAttributes:labelAttrs)
            let hit = rect.insetBy(dx:-5,dy:-5); occupied.append(hit); solarLabels.append((object.body,hit))
        }
    }

    private func clip(context: CGContext, strip: SIMD4<Float>?) {
        guard let strip else { context.clip(to: .zero); return }
        func point(_ x: Float, _ y: Float) -> CGPoint {
            screen(strip.w == 0 ? SIMD2(x, y) : SIMD2(y, x))
        }
        context.beginPath()
        context.move(to: point(-1, strip.x))
        context.addLine(to: point(1, strip.y))
        context.addLine(to: point(1, strip.z))
        context.addLine(to: point(-1, strip.z))
        context.closePath()
        context.clip()
    }

    /// Fallback spherical phase silhouette, using the same illuminated fraction and projected solar direction as Metal.
    private func drawSolarDisc(_ object: SolarRenderObject, at p: CGPoint, radius: CGFloat, context: CGContext) {
        let vertexColor = object.vertex.colorAndMagnitude
        let rgb = SkyRenderColor.sRGB(SIMD3(vertexColor.x, vertexColor.y, vertexColor.z))
        let color = UIColor(red:CGFloat(rgb.x),green:CGFloat(rgb.y),blue:CGFloat(rgb.z),alpha:1)
        let r = min(radius,max(bounds.width,bounds.height)*2)
        let rect = CGRect(x:-r,y:-r,width:2*r,height:2*r)
        context.saveGState(); defer { context.restoreGState() }
        context.translateBy(x:p.x,y:p.y)
        if object.body == .sun {
            if let gradient = CGGradient(colorsSpace:CGColorSpaceCreateDeviceRGB(),colors:[color.withAlphaComponent(0.15).cgColor,UIColor.clear.cgColor] as CFArray,locations:[0,1]) {
                context.drawRadialGradient(gradient,startCenter:.zero,startRadius:r,endCenter:.zero,endRadius:r*2.2,options:[])
            }
            context.setFillColor(color.cgColor); context.fillEllipse(in:rect); return
        }
        let light = object.vertex.lightAndKind
        let local = simd_transpose(camera.projectionBasis) * SIMD3(light.x,light.y,light.z)
        let bodyLocal = simd_transpose(camera.projectionBasis) * object.direction
        let projected = local - simd_dot(local,bodyLocal)*bodyLocal
        let angle = atan2(-CGFloat(projected.y),CGFloat(projected.x))
        let cosine = CGFloat(2*object.position.illuminatedFraction-1)
        if object.body == .saturn && r > 3 {
            let pole = object.vertex.poleAndRing
            let localPole = simd_transpose(camera.projectionBasis) * SIMD3(pole.x,pole.y,pole.z)
            let opening = max(0.025,abs(simd_dot(localPole,bodyLocal)))
            context.saveGState(); context.rotate(by:atan2(-CGFloat(localPole.y),CGFloat(localPole.x)) + .pi/2)
            context.setLineWidth(max(0.7,r*0.23)); context.setStrokeColor(color.withAlphaComponent(0.65).cgColor)
            let outer = r*CGFloat(pole.w), minor = outer*CGFloat(opening)
            context.strokeEllipse(in:CGRect(x:-outer,y:-minor,width:2*outer,height:2*minor)); context.restoreGState()
        }
        context.rotate(by:angle)
        context.setFillColor(color.withAlphaComponent(0.10).cgColor); context.fillEllipse(in:rect)
        context.beginPath()
        for i in 0...40 {
            let y = -1+CGFloat(i)/20, x = sqrt(max(0,1-y*y))
            let q = CGPoint(x:r*x,y:r*y)
            if i == 0 { context.move(to:q) } else { context.addLine(to:q) }
        }
        for i in (0...40).reversed() {
            let y = -1+CGFloat(i)/20, x = -cosine*sqrt(max(0,1-y*y))
            context.addLine(to:CGPoint(x:r*x,y:r*y))
        }
        context.closePath(); context.setFillColor(color.cgColor); context.fillPath()
    }

    private func drawTracking(context: CGContext) {
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        context.saveGState()
        defer { context.restoreGState() }
        context.setStrokeColor(UIColor.white.withAlphaComponent(0.65).cgColor)
        context.setLineWidth(1)
        let arms: [(CGFloat, CGFloat)] = [(1, 0), (-1, 0), (0, 1), (0, -1)]
        for (x, y) in arms {
            context.move(to: CGPoint(x: center.x + 5 * x, y: center.y + 5 * y))
            context.addLine(to: CGPoint(x: center.x + 13 * x, y: center.y + 13 * y))
        }
        context.strokePath()
        let direction: SIMD3<Float>
        if let marker = input.dynamicMarker { direction = marker.direction }
        else if input.guidanceDeepSky, let coordinate = input.selectedDeepSky?.coordinate { direction = input.equatorialToWorld * SIMD3<Float>(CoordinateConverter.equatorialVector(coordinate)) }
        else if let body = input.guidanceSolarBody, let item = (solarSnapshot ?? (drawsStars || !interpolateSolar ? input.solarSystem?.objects : input.solarSystem?.displayObjects))?.first(where:{ $0.body == body }) { direction = item.direction }
        else {
            guard let catalog = input.catalog else { return }
            let anchor: SIMD3<Float>?
            if let id = input.guidanceStarID, let index = catalog.starIndices[id] {
                let v = catalog.vertices[index].positionAndMagnitude; anchor = SIMD3(v.x,v.y,v.z)
            } else { anchor = catalog.constellations.objects.first { $0.definition.id == input.guidanceConstellationID }?.anchor }
            guard let anchor else { return }
            direction = input.equatorialToWorld * anchor
        }
        let local = simd_transpose(camera.projectionBasis) * camera.apparentDirection(direction)
        let separation = atan2(hypot(local.x, local.y), -local.z)
        guard separation > 2 * .pi / 180 else { return }
        var planar = SIMD2(local.x, -local.y)
        if simd_length(planar) < 0.0001 { planar = SIMD2(0, 1) }
        planar = simd_normalize(planar)
        let dx = CGFloat(planar.x), dy = CGFloat(planar.y)
        let tip = CGPoint(x: center.x + dx * 47, y: center.y + dy * 47)
        let base = CGPoint(x: tip.x - dx * 13, y: tip.y - dy * 13)
        context.setStrokeColor(UIColor(red: 1, green: 0.835, blue: 0.54, alpha: 1).cgColor)
        context.setLineWidth(2.5)
        context.setLineCap(.round)
        context.move(to: CGPoint(x: base.x - dy * 6, y: base.y + dx * 6))
        context.addLine(to: tip)
        context.addLine(to: CGPoint(x: base.x + dy * 6, y: base.y - dx * 6))
        context.strokePath()
    }

    private func drawFallbackDiscs(context: CGContext, aspect: Float) {
        guard let solar = input.solarSystem else { return }
        for object in solar.objects where SolarSystemRenderer.visible(object, input: input) {
            guard let center = point(for: object.direction, aspect: aspect) else { continue }
            let radius = SolarSystemRenderer.radiusPoints(object: object, camera: camera, height: Float(bounds.height))
            drawSolarDisc(object, at: center, radius: CGFloat(radius), context: context)
        }
    }

    private func drawHorizon(context: CGContext, plane: SkyGroundProjection) {
        guard abs(plane.plane.z) < abs(plane.plane.x) + abs(plane.plane.y),
              let strip = plane.strip else { return }
        let a = strip.w == 0 ? SIMD2<Float>(-1, strip.x) : SIMD2<Float>(strip.x, -1)
        let b = strip.w == 0 ? SIMD2<Float>(1, strip.y) : SIMD2<Float>(strip.y, 1)
        context.setStrokeColor(UIColor(red: 0.23, green: 0.43, blue: 0.65, alpha: 0.45).cgColor)
        context.setLineWidth(1)
        context.move(to: screen(a))
        context.addLine(to: screen(b))
        context.strokePath()
    }

    private static let groundGradient: CGGradient? = {
        let colors = [
            UIColor(red: 0.057, green: 0.085, blue: 0.127, alpha: 1).cgColor,
            UIColor(red: 0.032, green: 0.046, blue: 0.070, alpha: 1).cgColor,
            UIColor(red: 0.055, green: 0.073, blue: 0.100, alpha: 1).cgColor,
            UIColor(red: 0.059, green: 0.071, blue: 0.089, alpha: 1).cgColor
        ]
        return CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.linearSRGB),
                          colors: colors as CFArray, locations: [0, 0.055, 0.32, 1])
    }()

    private func drawGround(context: CGContext, plane: SkyGroundProjection) {
        guard let strip = plane.strip else { return }
        context.saveGState()
        defer { context.restoreGState() }
        clip(context: context, strip: strip)
        context.setAlpha(CGFloat(plane.opacity))
        let normal = SIMD2(plane.plane.x, -plane.plane.y)
        let extent = simd_length(normal)
        guard let gradient = Self.groundGradient else {
            context.setFillColor(UIColor(red: 0.059, green: 0.071, blue: 0.089, alpha: 1).cgColor)
            context.fill(bounds)
            return
        }
        if extent < 0.00001 {
            let center = CGPoint(x: bounds.midX, y: bounds.midY)
            let radius = bounds.height / (2 * CGFloat(camera.tangentHalfFOV))
            context.drawRadialGradient(gradient, startCenter: center, startRadius: radius * 3,
                                       endCenter: center, endRadius: 0, options: [.drawsBeforeStartLocation])
            return
        }
        let unit = normal / extent
        let halfHeight = Float(bounds.height) * 0.5
        let offset = plane.plane.z * halfHeight / extent
        let start = CGPoint(x: bounds.midX - CGFloat(unit.x * offset), y: bounds.midY - CGFloat(unit.y * offset))
        let range = halfHeight / extent
        let end = CGPoint(x: start.x - CGFloat(unit.x * range), y: start.y - CGFloat(unit.y * range))
        context.drawLinearGradient(gradient, start: start, end: end, options: [.drawsAfterEndLocation])
    }

    /// CPU-only fallback. Project the original PNG through the same J2000
    /// inverse rotation as Metal, using the existing artwork triangle drawer.
    private func drawMilkyWay(_ image: UIImage, context: CGContext, plane: SkyGroundProjection) {
        let transform = simd_transpose(input.equatorialToWorld) * plane.basis
        let daylight = input.atmosphere ? min(1, max(0, (input.solarAltitude + 12) / 13)) : 0
        let exposure = (input.cinematicEffects ? 0.18 : 0.16) * (input.atmosphere ? 1 - input.lightPollution : 1)
        let width = image.size.width
        let height = image.size.height
        func uv(_ p: SIMD2<Float>) -> SIMD2<Float> {
            let eq = simd_normalize(transform * SIMD3(p.x, p.y, 1))
            return SIMD2(0.5 - atan2(eq.y, eq.x) / (2 * .pi), 0.5 - asin(min(1, max(-1, eq.z))) / .pi)
        }
        func triangle(_ a: SIMD2<Float>, _ b: SIMD2<Float>, _ c: SIMD2<Float>,
                      _ ta: SIMD2<Float>, _ tb: SIMD2<Float>, _ tc: SIMD2<Float>, depth: Int) {
            let mid = (a + b + c) / 3
            let world = simd_normalize(plane.basis * SIMD3(mid.x, mid.y, 1))
            let air = min(1, max(0, 1 + world.y / 0.035))
            let alpha = CGFloat(exposure * (1 - daylight * air))
            guard alpha > 0.001 else { return }
            let center = uv(mid)
            func unwrap(_ value: SIMD2<Float>) -> SIMD2<Float> {
                SIMD2(value.x - round(value.x - center.x), value.y)
            }
            let u = unwrap(ta), v = unwrap(tb), w = unwrap(tc)
            let error = simd_length((u + v + w) / 3 - center)
            if depth < 4 && error > 0.0008 {
                let ab = (a + b) / 2, bc = (b + c) / 2, ca = (c + a) / 2
                let x = uv(ab), y = uv(bc), z = uv(ca)
                triangle(a, ab, ca, ta, x, z, depth: depth + 1)
                triangle(ab, b, bc, x, tb, y, depth: depth + 1)
                triangle(ca, bc, c, z, y, tc, depth: depth + 1)
                triangle(ab, bc, ca, x, y, z, depth: depth + 1)
                return
            }
            func draw(_ shift: Float) {
                func source(_ p: SIMD2<Float>) -> CGPoint {
                    CGPoint(x: CGFloat(p.x + shift) * width, y: CGFloat(p.y) * height)
                }
                drawTriangle((source(u), screen(a)), (source(v), screen(b)), (source(w), screen(c)),
                             image: image, context: context, blend: .plusLighter, alpha: alpha)
            }
            draw(0)
            if min(u.x, v.x, w.x) < 0 { draw(1) }
            if max(u.x, v.x, w.x) > 1 { draw(-1) }
        }
        context.saveGState()
        defer { context.restoreGState() }
        context.setShouldAntialias(false)
        let rows = 12
        let columns = max(4, Int(Float(rows) * Float(bounds.width / bounds.height)))
        let step = SIMD2<Float>(2 / Float(columns), 2 / Float(rows))
        for y in 0..<rows {
            for x in 0..<columns {
                let a = SIMD2<Float>(-1, -1) + SIMD2(Float(x), Float(y)) * step
                let b = a + SIMD2(step.x, 0), c = a + SIMD2(0, step.y), d = a + step
                let ta = uv(a), tb = uv(b), tc = uv(c), td = uv(d)
                triangle(a, b, c, ta, tb, tc, depth: 0)
                triangle(c, b, d, tc, tb, td, depth: 0)
            }
        }
    }

    private func drawRealSky(context: CGContext, aspect: Float, plane: SkyGroundProjection) {
        if !input.cameraMode {
            context.setFillColor(UIColor(red: 2/255, green: 5/255, blue: 13/255, alpha: 1).cgColor)
            context.fill(bounds)
            if input.milkyWay, let map = fallbackMap {
                drawMilkyWay(map, context: context, plane: plane)
            }
        }
        guard let catalog = input.catalog else { return }
        if input.showsConstellations {
            for item in catalog.constellations.objects {
                let selected = item.definition.id == input.selectedConstellationID
                let opacity = selected ? 0.9 : CGFloat(input.constellationOpacity * SkyVisualStyle.unfocusedLineOpacity) * (input.selectedConstellationID == nil ? 1 : 0.55)
                drawLines(catalog.constellationVertices, range: item.range, context: context, aspect: aspect, opacity: opacity, width: selected ? 1.5 : 1)
            }
        }
        let count = input.visibleVertexCount(camera: camera)
        
        let upperLimit = input.stellarFadeLimit(camera: camera)
        let lowerLimit = input.stellarFadeLimit(camera: camera, below: true)
        let referenceTanHalfFOV: Float = 0.63707026 // tan(65° / 2)
        let zoomExponent: Float = 0.55
        let rawZoom = max(0.72, pow(referenceTanHalfFOV / max(camera.tangentHalfFOV, 0.0002), zoomExponent))
        let zoomScale = rawZoom <= 2 ? rawZoom : 2 + 0.8 * (1 - exp(-(rawZoom - 2) / 0.8))
        func drawStar(_ index: Int) {
            guard input.isVisible(index: index, count: count) else { return }
            let vertex = catalog.vertices[index]
            let v = vertex.positionAndMagnitude
            let direction = input.equatorialToWorld * SIMD3(v.x, v.y, v.z)
            guard input.showsBelow || direction.y >= 0, let p = point(for: direction, aspect: aspect) else { return }
            let selected = index == input.selectedIndex
            let limit = direction.y < 0 ? lowerLimit : upperLimit
            guard v.w <= limit || selected || (input.showsConstellations && vertex.color.w > 0.5) else { return }
            let flux = pow(10.0, -0.4 * min(11.5, max(-2.5, v.w - 0.5)))
            let response = pow(flux, 0.28)
            let baseSize = min(10.5, max(2.1, 2.1 + 3.6 * response))
            let size = selected ? max(baseSize * zoomScale, 3.6 * zoomScale) : min(22.0, max(1.8, baseSize * zoomScale))
            let radius = CGFloat(size * 0.5)
            let magnitudePhase = min(1, max(0, (v.w - 2) / 3))
            let fadeWidth = 0.75 - 0.20 * magnitudePhase * magnitudePhase * (3 - 2 * magnitudePhase)
            let t = min(1.0, max(0.0, (limit - v.w) / fadeWidth))
            let smooth = t * t * (3 - 2 * t)
            let floor: Float = input.showsConstellations && vertex.color.w > 0.5 ? 0.28 : 0
            let fade = floor + (1 - floor) * smooth
            var brightness = min(1.0, max(0.095, 0.095 + 0.70 * response)) * fade
            if selected { brightness = max(brightness, 0.72) }
            if input.atmosphere && !input.cameraMode && input.extinction > 0 {
                let height = max(0, direction.y)
                let degrees = asin(min(1, height)) * 180 / Float.pi
                let airmass = 1 / (height + 0.50572 * pow(degrees + 6.07995, -1.6364))
                let transmission = pow(10, -0.4 * input.extinction * airmass)
                let t = min(1, max(0, -direction.y / 0.012))
                brightness *= transmission + (1 - transmission) * t * t * (3 - 2 * t)
            }
            let alpha = CGFloat(min(1.0, brightness * input.brightness))
            let haloStrength = max(0, min(1, (brightness - 0.42) / (0.95 - 0.42)))
            let halo = haloStrength * haloStrength * (3 - 2 * haloStrength)
            let rgb = SkyRenderColor.sRGB(SIMD3(vertex.color.x, vertex.color.y, vertex.color.z))
            let color = UIColor(red: CGFloat(rgb.x), green: CGFloat(rgb.y), blue: CGFloat(rgb.z), alpha: alpha)
            if halo > 0.01 {
                context.setFillColor(color.withAlphaComponent(alpha * CGFloat(0.28 * halo)).cgColor)
                context.fillEllipse(in: CGRect(x: p.x - radius, y: p.y - radius, width: radius * 2, height: radius * 2))
            }
            let coreRadius = radius * 0.52
            context.setFillColor(color.cgColor)
            context.fillEllipse(in: CGRect(x: p.x - coreRadius, y: p.y - coreRadius, width: coreRadius * 2, height: coreRadius * 2))
        }
        if count <= 8000 {
            for index in 0..<count { drawStar(index) }
            if input.showsConstellations { for index in catalog.constellations.endpointIndices where index >= count { drawStar(index) } }
            if let index = input.selectedIndex, index >= count, !input.showsConstellations || !catalog.constellations.endpointIndices.contains(index) { drawStar(index) }
        } else {
            let cap = SkyVisibilityCap(input: input, camera: camera, size: bounds.size, padding: 24)
            fallbackCandidates.update(identity: catalog.identity, cap: cap, index: catalog.spatialIndex, timestamp: frameTimestamp)
            for index in fallbackCandidates.indices { drawStar(Int(index)) }
        }
    }

    private func screen(_ p: SIMD2<Float>) -> CGPoint {
        CGPoint(x: CGFloat((p.x + 1) / 2) * bounds.width, y: CGFloat((1 - p.y) / 2) * bounds.height)
    }

    private func drawLines(_ vertices: [SIMD4<Float>], range: Range<Int>, context: CGContext, aspect: Float, opacity: CGFloat, width: CGFloat) {
        context.setStrokeColor(UIColor(red: 0.518, green: 0.725, blue: 0.91, alpha: opacity).cgColor)
        context.setLineWidth(width)
        for index in stride(from: range.lowerBound, to: range.upperBound, by: 2) {
            guard let (a, b) = ConstellationRenderer.project(vertices[index], vertices[index + 1], input: input, camera: camera, aspect: aspect) else { continue }
            context.move(to: screen(a)); context.addLine(to: screen(b))
        }
        context.strokePath()
    }

    private func drawConstellationLabels(catalog: SkyRenderCatalog, context: CGContext, aspect: Float, safeBounds: CGRect, attrs: CachedAttributes, occupied: inout LabelOccupancyGrid) {
        let selected = input.selectedConstellationID
        let focused = input.cinematicEffects && !input.cameraMode ? cinematicFocus.id : nil
        func drawItem(_ item: ResolvedConstellation, isSelected: Bool, isFocused: Bool = false) {
            guard isSelected || input.showsConstellationNames, let anchor = item.anchor,
                  isSelected || !item.range.isEmpty || camera.verticalFieldOfViewDegrees < 25 else { return }
            if isSelected {
                context.setStrokeColor(UIColor(red: 0.52, green: 0.73, blue: 0.91, alpha: 0.9).cgColor); context.setLineWidth(1)
                for index in item.starIndices {
                    let v = catalog.vertices[index].positionAndMagnitude
                    let d = input.equatorialToWorld * SIMD3(v.x, v.y, v.z)
                    if (input.showsBelow || d.y >= 0), let center = point(for: d, aspect: aspect) { context.strokeEllipse(in: CGRect(x: center.x-5, y: center.y-5, width: 10, height: 10)) }
                }
            }
            let direction = input.equatorialToWorld * anchor
            guard input.showsBelow || direction.y >= 0, let p = point(for: direction, aspect: aspect) else { return }
            let label = item.definition.localizedName
            let opacity = isFocused && !isSelected ? CGFloat(cinematicFocus.title) : 1
            guard opacity > 0.001 else { return }
            let labelAttrs = isSelected ? attrs.selectedConstellation : isFocused ? attrs.focusedConstellation : attrs.constellation
            let size = measureText(label, styleKey: isSelected ? "cs" : isFocused ? "cf" : "ct", attributes: labelAttrs)
            let rect = CGRect(x: p.x - size.width / 2, y: p.y - size.height - 6, width: size.width, height: size.height)
            guard safeBounds.contains(rect), !occupied.intersects(rect) else { return }
            context.saveGState()
            context.setAlpha(opacity)
            (label as NSString).draw(in: rect, withAttributes: labelAttrs)
            context.restoreGState()
            let padded = rect.insetBy(dx: -6, dy: -5)
            constellationLabels.append((item.definition.id, padded)); occupied.append(padded)
        }
        if let selected, let item = catalog.constellations.objects.first(where: { $0.definition.id == selected }) {
            drawItem(item, isSelected: true)
        }
        guard input.showsConstellationNames else { return }
        if let focused, focused != selected, let item = catalog.constellations.objects.first(where: { $0.definition.id == focused }) {
            drawItem(item, isSelected: false, isFocused: true)
        }
        for item in catalog.constellations.objects where item.definition.id != selected && item.definition.id != focused {
            drawItem(item, isSelected: false)
        }
    }

    private func drawConstellationResources(context: CGContext, aspect: Float) {
        guard let catalog = input.catalog else { return }
        if drawsStars, input.showsBoundaries {
            for item in catalog.constellations.objects where !item.boundaryVertices.isEmpty {
                context.setLineDash(phase: 0, lengths: [4, 5])
                drawLines(item.boundaryVertices, range: 0..<item.boundaryVertices.count, context: context, aspect: aspect, opacity: 0.35, width: 0.8)
                context.setLineDash(phase: 0, lengths: [])
            }
        }
        guard drawsStars, input.showsArtwork, !activeArtworks.isEmpty else { return }
        for slot in activeArtworks.prefix(MultiArtworkController.maxArtworks) {
            guard let mesh = catalog.artworkMeshes.first(where: { $0.id == slot.id }),
                  mesh.visible(camera:camera,transform:input.equatorialToWorld,aspect:aspect),
                  let image = imageCache.object(forKey: mesh.artwork.imageKey as NSString),
                  let item = catalog.constellations.objects.first(where: { $0.definition.id == slot.id }) else { continue }
            drawArtwork(image, artwork: mesh.artwork, mesh: mesh, item: item, slot: slot, context: context, aspect: aspect)
        }
    }

    private func drawTriangle(_ a: (CGPoint, CGPoint), _ b: (CGPoint, CGPoint), _ c: (CGPoint, CGPoint),
                              image: UIImage, context: CGContext, blend: CGBlendMode, alpha: CGFloat) {
        func difference(_ p: CGPoint, _ q: CGPoint) -> CGPoint { CGPoint(x: p.x - q.x, y: p.y - q.y) }
        let u = difference(b.0, a.0), v = difference(c.0, a.0), x = difference(b.1, a.1), y = difference(c.1, a.1)
        let det = u.x*v.y - u.y*v.x
        guard abs(det) > 0.0001 else { return }
        let m11 = (x.x*v.y - y.x*u.y)/det, m21 = (y.x*u.x - x.x*v.x)/det
        let m12 = (x.y*v.y - y.y*u.y)/det, m22 = (y.y*u.x - x.y*v.x)/det
        let transform = CGAffineTransform(a: m11, b: m12, c: m21, d: m22, tx: a.1.x-m11*a.0.x-m21*a.0.y, ty: a.1.y-m12*a.0.x-m22*a.0.y)
        context.saveGState(); context.move(to: a.1); context.addLine(to: b.1); context.addLine(to: c.1); context.closePath(); context.clip()
        context.concatenate(transform); image.draw(at: .zero, blendMode: blend, alpha: alpha)
        context.restoreGState()
    }

    private func drawArtwork(_ image: UIImage, artwork: ConstellationArtwork, mesh: SkyArtworkGeometry, item: ResolvedConstellation, slot: ArtworkDisplaySlot, context: CGContext, aspect: Float) {
        let opacity = input.artworkOpacity + (0.45 - input.artworkOpacity) * slot.selectionWeight
        let alpha = CGFloat(max(0, min(1, opacity))) * CGFloat(artwork.opacityMultiplier) * CGFloat(slot.opacityFactor)
        guard alpha > 0.001 else { return }
        let t = camera.tangentHalfFOV
        let nearPlane: Float = 0.001

        struct ClipVertex {
            let position: SIMD3<Float>
            let uv: SIMD2<Float>
        }

        func clipPolygon(_ polygon: [ClipVertex], distance: (SIMD3<Float>) -> Float) -> [ClipVertex] {
            guard !polygon.isEmpty else { return [] }
            var output: [ClipVertex] = []
            output.reserveCapacity(polygon.count + 1)
            var previous = polygon[polygon.count - 1]
            var previousDist = distance(previous.position)
            for current in polygon {
                let currentDist = distance(current.position)
                if currentDist >= 0 {
                    if previousDist < 0 {
                        let fraction = previousDist / (previousDist - currentDist)
                        output.append(ClipVertex(
                            position: previous.position + (current.position - previous.position) * fraction,
                            uv: previous.uv + (current.uv - previous.uv) * fraction
                        ))
                    }
                    output.append(current)
                } else if previousDist >= 0 {
                    let fraction = previousDist / (previousDist - currentDist)
                    output.append(ClipVertex(
                        position: previous.position + (current.position - previous.position) * fraction,
                        uv: previous.uv + (current.uv - previous.uv) * fraction
                    ))
                }
                previous = current
                previousDist = currentDist
            }
            return output
        }

        func projectUnclipped(_ local: SIMD3<Float>) -> CGPoint {
            let depth = -local.z
            let ndc = camera.projectionSigns * SIMD2(local.x / (depth * t * aspect), local.y / (depth * t))
            return CGPoint(x: CGFloat((ndc.x + 1) / 2) * bounds.width, y: CGFloat((1 - ndc.y) / 2) * bounds.height)
        }

        let imageWidth = CGFloat(image.size.width)
        let imageHeight = CGFloat(image.size.height)
        for index in stride(from:0,to:mesh.vertices.count,by:3) {
            var polygon = (0..<3).map { offset -> ClipVertex in
                let vertex = mesh.vertices[index + offset]
                let d = vertex.direction
                return ClipVertex(position: input.equatorialToWorld * SIMD3(d.x, d.y, d.z), uv: vertex.uv)
            }
            if !input.showsBelow {
                polygon = clipPolygon(polygon) { $0.y }
                guard polygon.count >= 3 else { continue }
            }
            let localPolygon = polygon.map {
                ClipVertex(position: camera.orientation.inverse.act(camera.apparentDirection($0.position)), uv: $0.uv)
            }
            let clipped = clipPolygon(localPolygon) { -$0.z - nearPlane }
            guard clipped.count >= 3 else { continue }
            let samples = clipped.map { vertex in
                (CGPoint(x: CGFloat(vertex.uv.x) * imageWidth, y: CGFloat(vertex.uv.y) * imageHeight),
                 projectUnclipped(vertex.position))
            }
            for i in 1..<(samples.count - 1) {
                drawTriangle(samples[0], samples[i], samples[i + 1], image: image, context: context,
                             blend: artwork.effectiveBlend == .additive ? .plusLighter : .normal, alpha: alpha)
            }
        }
    }

    private func point(for direction: SIMD3<Float>, aspect: Float) -> CGPoint? {
        guard let position = camera.project(direction: direction, aspect: aspect) else { return nil }
        return CGPoint(x: CGFloat((position.x + 1) / 2) * bounds.width, y: CGFloat((1 - position.y) / 2) * bounds.height)
    }

    private func drawLabel(_ text: String, point: CGPoint, styleKey: String, identity: String? = nil, attributes: [NSAttributedString.Key: Any], safeBounds: CGRect, occupied: inout LabelOccupancyGrid) {
        let size = measureText(text, styleKey: styleKey, attributes: attributes)
        let key = "\(styleKey):\(identity ?? text)"
        let preferred = previousPlacements[key] ?? 0
        // Keep the previous anchor while it fits. Deterministic alternatives reduce
        // disappearing labels near a neighbor or the edge of the safe area.
        for attempt in 0..<4 {
            let placement = (preferred + attempt) % 4
            let x = placement % 2 == 0 ? point.x + 8 : point.x - size.width - 8
            let y = placement < 2 ? point.y - size.height - 2 : point.y + 4
            let rect = CGRect(origin: CGPoint(x: x, y: y), size: size)
            let collisionRect = previousPlacements[key] == placement ? rect : rect.insetBy(dx: -2, dy: -1)
            guard safeBounds.contains(rect), !occupied.intersects(collisionRect) else { continue }
            (text as NSString).draw(in: rect, withAttributes: attributes)
            occupied.append(rect.insetBy(dx: -6, dy: -3))
            currentPlacements[key] = placement
            return
        }
    }
}

/// Reusable buckets of rectangle references. Exact intersections are tested only
/// for labels sharing a screen cell, so typography and padding remain unchanged.
private struct LabelOccupancyGrid {
    private struct Entry {
        let rect: CGRect
        let next: Int
    }
    private let cellSize: CGFloat = 48
    private var columns = 1
    private var rows = 1
    private var heads: [Int] = []
    private var entries: [Entry] = []

    mutating func reset(size: CGSize) {
        columns = max(1, Int(ceil(size.width / cellSize)))
        rows = max(1, Int(ceil(size.height / cellSize)))
        let count = columns * rows
        if heads.count != count { heads = Array(repeating: -1, count: count) }
        else { for index in heads.indices { heads[index] = -1 } }
        entries.removeAll(keepingCapacity: true)
    }

    private func cells(_ rect: CGRect) -> (ClosedRange<Int>, ClosedRange<Int>) {
        let x = max(0, min(columns - 1, Int(floor(rect.minX / cellSize))))...max(0, min(columns - 1, Int(floor(rect.maxX / cellSize))))
        let y = max(0, min(rows - 1, Int(floor(rect.minY / cellSize))))...max(0, min(rows - 1, Int(floor(rect.maxY / cellSize))))
        return (x, y)
    }

    mutating func append(_ rect: CGRect) {
        let (xs, ys) = cells(rect)
        for y in ys {
            for x in xs {
                let cell = y * columns + x
                entries.append(Entry(rect: rect, next: heads[cell]))
                heads[cell] = entries.count - 1
            }
        }
    }

    func intersects(_ rect: CGRect) -> Bool {
        let (xs, ys) = cells(rect)
        for y in ys {
            for x in xs {
                var index = heads[y * columns + x]
                while index >= 0 {
                    let entry = entries[index]
                    if entry.rect.intersects(rect) { return true }
                    index = entry.next
                }
            }
        }
        return false
    }
}
