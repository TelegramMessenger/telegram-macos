import AppKit
import Metal
import MetalEngine
import TGUIKit

final class ProfileGiftDropLayer: MetalEngineSubjectLayer, MetalEngineSubject {
    struct Parameters: Equatable {
        var geometry: SIMD4<Float>
        var motion: SIMD4<Float>
        var pullSquash: SIMD4<Float>
        var tint: SIMD4<Float>
        var extra: SIMD4<Float>
    }

    enum Pass: String, CaseIterable {
        case body = "profileGiftDropBodyFragment"
        case front = "profileGiftDropFrontFragment"
        case lensMap = "profileGiftLensMapFragment"
        case lensMask = "profileGiftLensMaskFragment"
        case rim = "profileGiftLightFragment"
        case club = "profileClubFragment"
    }

    private struct Renderer {
        let pipelines: [Pass: MTLRenderPipelineState]
        let emptyTexture: MTLTexture
    }

    private static let renderer: Renderer? = {
        guard MTLCreateSystemDefaultDevice() != nil else { return nil }
        let device = MetalEngine.shared.device
        guard let library = try? device.makeDefaultLibrary(bundle: .module),
              let dropVertex = library.makeFunction(name: "profileGiftDropVertex") else { return nil }
        let clubVertex = library.makeFunction(name: "profileClubVertex")
        var pipelines: [Pass: MTLRenderPipelineState] = [:]
        for pass in Pass.allCases {
            guard let vertex = pass == .club ? clubVertex : dropVertex,
                  let fragment = library.makeFunction(name: pass.rawValue) else {
                if pass == .club { continue }
                return nil
            }
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = vertex
            descriptor.fragmentFunction = fragment
            let attachment = descriptor.colorAttachments[0]!
            attachment.pixelFormat = .bgra8Unorm
            attachment.isBlendingEnabled = true
            attachment.sourceRGBBlendFactor = .one
            attachment.destinationRGBBlendFactor = .oneMinusSourceAlpha
            attachment.sourceAlphaBlendFactor = .one
            attachment.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            guard let pipeline = MetalEngine.shared.pipelineCache.makeRenderPipelineState(descriptor: descriptor) else {
                if pass == .club { continue }
                return nil
            }
            pipelines[pass] = pipeline
        }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 1, height: 1, mipmapped: false)
        guard let empty = device.makeTexture(descriptor: descriptor) else { return nil }
        var pixel: UInt32 = 0
        empty.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &pixel, bytesPerRow: 4)
        return Renderer(pipelines: pipelines, emptyTexture: empty)
    }()

    private final class State: RenderToLayerState {
        let pipelineState: MTLRenderPipelineState

        required init?(device: MTLDevice) {
            guard let pipeline = renderer?.pipelines[.body] else { return nil }
            pipelineState = pipeline
        }
    }

    static var isAvailable: Bool { renderer != nil }
    static var supportsClubLighting: Bool { renderer?.pipelines[.club] != nil }

    var internalData: MetalEngineSubjectInternalData?
    private let pass: Pass
    private var parameters: Parameters?
    private var stars: [Float] = []
    private var symbol: MTLTexture?

    override var contentsRect: CGRect {
        get { super.contentsRect }
        set {
            if pass == .club {
                super.contentsRect = CGRect(x: newValue.minX, y: 1 - newValue.maxY,
                                            width: newValue.width, height: newValue.height)
            } else {
                super.contentsRect = newValue
            }
        }
    }

    init(pass: Pass) {
        self.pass = pass
        super.init()
        isOpaque = false
        if pass == .rim {
            compositingFilter = "plusL"
        }
    }

    override init(layer: Any) {
        self.pass = (layer as? ProfileGiftDropLayer)?.pass ?? .body
        super.init(layer: layer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(frame: CGRect, parameters: Parameters, stars: [Float] = [], symbol: MTLTexture? = nil) {
        guard self.frame != frame || self.parameters != parameters || self.stars != stars || self.symbol !== symbol || contents == nil else { return }
        self.frame = frame
        self.parameters = parameters
        self.stars = stars
        self.symbol = symbol
        setNeedsUpdate()
    }

    func updateRim(frame: CGRect, radius: CGFloat, scale: CGFloat, lights: [Float]) {
        let center = SIMD4<Float>(Float(frame.width / 2), Float(frame.height / 2), Float(radius), Float(scale))
        let parameters = Parameters(geometry: center, motion: .zero, pullSquash: .zero, tint: .zero, extra: .zero)
        contentsScale = scale
        update(frame: frame, parameters: parameters, stars: lights)
    }

    func updateClub(in profile: NSView, extendingTo backdrop: NSView, mirror: CALayer, avatar: CGRect, night: CGFloat, pulse: ProfileOrbitPulse, fallback: NSColor, lights: [Float]) {
        let bounds = profile.bounds
        guard let window = profile.window, backdrop.window === window,
              backdrop.bounds.width > bounds.width, !backdrop.bounds.isEmpty else {
            mirror.isHidden = true
            updateClub(frame: bounds, avatar: avatar, night: night, pulse: pulse, fallback: fallback, lights: lights)
            return
        }
        let frame = profile.convert(backdrop.bounds, from: backdrop)
        let offsetX = bounds.minX - frame.minX
        let offsetY = frame.maxY - bounds.maxY
        var sharedLights = lights
        for index in stride(from: 0, to: lights.count - 6, by: 7) {
            sharedLights[index] += Float(offsetX)
            sharedLights[index + 1] += Float(offsetY)
        }
        mirror.frame = backdrop.bounds
        updateClub(frame: frame, avatar: avatar.offsetBy(dx: offsetX, dy: offsetY), night: night, pulse: pulse, fallback: fallback, lights: sharedLights)
        mirror.isHidden = false
    }

    func hideClub() {
        guard !isHidden else { return }
        isHidden = true
        clear()
    }

    func updateClub(frame: CGRect, avatar: CGRect, night: CGFloat, pulse: ProfileOrbitPulse, fallback: NSColor, lights: [Float]) {
        isHidden = false
        let parameters = Parameters(
            geometry: SIMD4(Float(avatar.midX), Float(avatar.midY), Float(avatar.width / 2), 1),
            motion: SIMD4(Float(pulse.on * pulse.beat), Float(pulse.on * pulse.bass), 1, 0),
            pullSquash: SIMD4(Float(fallback.redComponent), Float(fallback.greenComponent), Float(fallback.blueComponent), 0),
            tint: .zero, extra: SIMD4(Float(night), 0, 0, 0))
        update(frame: frame, parameters: parameters, stars: lights)
    }

    func update(context: MetalEngineSubjectContext) {
        guard let parameters, !bounds.isEmpty else { return }
        let scale = CGFloat(parameters.geometry.w)
        let size = RenderSize(width: Int((bounds.width * scale).rounded()), height: Int((bounds.height * scale).rounded()))
        guard size.width > 0, size.height > 0 else { return }
        let stars = self.stars
        let pass = self.pass
        let symbol = self.symbol
        context.renderToLayer(spec: RenderLayerSpec(size: size, prefersDedicatedSurface: true), state: State.self, layer: self) { encoder, placement in
            Self.draw(pass, encoder: encoder, rect: placement.effectiveRect, size: CGSize(width: size.width, height: size.height), parameters: parameters, stars: stars, symbol: symbol)
        }
    }

    func clear() {
        parameters = nil
        if contents != nil { releaseSurface() }
    }

    static func draw(_ pass: Pass, encoder: MTLRenderCommandEncoder, rect: CGRect, size: CGSize, parameters: Parameters, stars: [Float] = [], symbol: MTLTexture? = nil) {
        guard let renderer, let pipeline = renderer.pipelines[pass] else { return }
        encoder.setRenderPipelineState(pipeline)
        var rect = SIMD4<Float>(Float(rect.minX), Float(rect.minY), Float(rect.width), Float(rect.height))
        var resolution = SIMD2<Float>(Float(size.width), Float(size.height))
        var parameters = parameters
        encoder.setVertexBytes(&rect, length: MemoryLayout.size(ofValue: rect), index: 0)
        encoder.setVertexBytes(&resolution, length: MemoryLayout.size(ofValue: resolution), index: 1)
        if pass == .rim {
            let radius = parameters.geometry.z
            let lightParameters = [SIMD4(parameters.geometry.x, parameters.geometry.y, radius, radius), SIMD4(parameters.geometry.w, 1, radius, 0)]
            lightParameters.withUnsafeBytes { data in
                encoder.setFragmentBytes(data.baseAddress!, length: data.count, index: 0)
            }
        } else if pass == .club {
            let clubParameters = [
                SIMD4(parameters.geometry.x, parameters.geometry.y, parameters.geometry.z, parameters.extra.x),
                parameters.motion, parameters.pullSquash,
            ]
            clubParameters.withUnsafeBytes { data in
                encoder.setFragmentBytes(data.baseAddress!, length: data.count, index: 0)
            }
        } else {
            encoder.setFragmentBytes(&parameters, length: MemoryLayout.size(ofValue: parameters), index: 0)
        }
        if pass == .body || pass == .front || pass == .rim || pass == .club {
            var count = Int32(stars.count)
            if stars.isEmpty {
                var empty: Float = 0
                encoder.setFragmentBytes(&empty, length: MemoryLayout<Float>.size, index: 1)
            } else {
                stars.withUnsafeBytes { data in
                    encoder.setFragmentBytes(data.baseAddress!, length: data.count, index: 1)
                }
            }
            encoder.setFragmentBytes(&count, length: MemoryLayout.size(ofValue: count), index: 2)
            if pass == .body || pass == .front {
                encoder.setFragmentTexture(symbol ?? renderer.emptyTexture, index: 0)
            }
        }
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
    }

    static func symbolAtlas(_ image: CGImage) -> MTLTexture? {
        let width = 118
        let height = 64
        let bytesPerRow = width * 4
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: width, height: height, mipmapped: false)
        descriptor.usage = .shaderRead
        guard let texture = MetalEngine.shared.device.makeTexture(descriptor: descriptor),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: bytesPerRow,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = context.data else { return nil }
        context.clear(CGRect(x: 0, y: 0, width: width, height: height))
        context.interpolationQuality = .high
        for (x, level) in [(0, 64), (66, 32), (100, 16)] {
            context.draw(image, in: CGRect(x: x, y: height - level, width: level, height: level))
        }
        texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: data, bytesPerRow: bytesPerRow)
        return texture
    }
}

private final class ProfileGiftLens: NSObject, CALayerDelegate {
    let layer = SimpleLayer()
    private let capture = SimpleLayer()
    private let backdrop: CALayer
    private let map = ProfileGiftDropLayer(pass: .lensMap)
    private let mask = ProfileGiftDropLayer(pass: .lensMask)
    private let displacement: NSObject
    private var amount: CGFloat = 0

    init?(scale: CGFloat) {
        let selector = NSSelectorFromString("filterWithName:")
        guard let filterClass = NSClassFromString("CAFilter") as AnyObject as? NSObjectProtocol,
              filterClass.responds(to: selector),
              let displacement = filterClass.perform(selector, with: "displacementMap")?.takeUnretainedValue() as? NSObject,
              let backdrop = ee2_createBackdropLayer() else { return nil }
        self.displacement = displacement
        self.backdrop = backdrop
        super.init()

        backdrop.delegate = self
        backdrop.setValue(scale as NSNumber, forKey: "scale")
        backdrop.rasterizationScale = scale
        if let blur = ee2_makeBlurFilter() {
            blur.setValue(0.5 as NSNumber, forKey: "inputRadius")
            backdrop.filters = [blur]
        }
        capture.addSublayer(backdrop)
        let mapName = "profileGiftLensMap"
        map.name = mapName
        map.zPosition = -1
        map.contentsScale = 1
        map.magnificationFilter = .linear
        capture.addSublayer(map)
        displacement.setValue(mapName, forKey: "inputSourceSublayerName")
        displacement.setValue(NSValue(point: CGPoint(x: 0.5, y: 0.5)), forKey: "inputOffset")
        layer.mask = mask
        layer.addSublayer(capture)
    }

    func action(for layer: CALayer, forKey event: String) -> CAAction? { NSNull() }

    func update(center: CGPoint, bodyFrame: CGRect, parameters: ProfileGiftDropLayer.Parameters) {
        let radius = CGFloat(parameters.geometry.z)
        let needed = radius * 1.49 * 1.1
        if amount < needed || amount > needed * 1.3 {
            amount = (needed * 1.15 / 2).rounded(.up) * 2
            displacement.setValue(-amount as NSNumber, forKey: "inputAmount")
            capture.filters = [displacement]
        }
        let side = max(32, (((radius + amount + 2) * 2) / 32).rounded(.up) * 32)
        let frame = CGRect(x: (center.x - side / 2).rounded(), y: (center.y - side / 2).rounded(), width: side, height: side)
        layer.frame = frame
        capture.frame = layer.bounds
        backdrop.frame = capture.bounds
        let scale = CGFloat(parameters.geometry.w)
        if backdrop.rasterizationScale != scale {
            backdrop.setValue(scale as NSNumber, forKey: "scale")
            backdrop.rasterizationScale = scale
        }
        var mapParameters = parameters
        mapParameters.geometry.x = Float(center.x - frame.minX)
        mapParameters.geometry.y = Float(center.y - frame.minY)
        mapParameters.geometry.w = 1
        mapParameters.tint.w = 0.7
        mapParameters.extra.z = Float(amount)
        mapParameters.extra.w = 1.47
        map.update(frame: capture.bounds, parameters: mapParameters)
        mask.contentsScale = scale
        mask.update(frame: bodyFrame.offsetBy(dx: -frame.minX, dy: -frame.minY), parameters: parameters)
    }
}

final class ProfileGiftGlass {
    private let body: ProfileGiftDropLayer
    private let front: ProfileGiftDropLayer
    private var lens: ProfileGiftLens?
    private let color: SIMD3<Float>
    private var symbol: MTLTexture?
    private var hasLens = false
    private weak var host: CALayer?

    init?(tint: NSColor) {
        guard ProfileGiftDropLayer.isAvailable else { return nil }
        body = ProfileGiftDropLayer(pass: .body)
        front = ProfileGiftDropLayer(pass: .front)
        let tint = tint.usingColorSpace(.sRGB) ?? NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
        color = SIMD3<Float>(Float(tint.redComponent), Float(tint.greenComponent), Float(tint.blueComponent))
    }

    func attach(to host: CALayer, sticker: CALayer) {
        self.host = host
        host.allowsGroupOpacity = true
        host.addSublayer(body)
        host.addSublayer(sticker)
        host.addSublayer(front)
    }

    func setSymbol(_ image: CGImage) -> Bool {
        guard symbol == nil, let atlas = ProfileGiftDropLayer.symbolAtlas(image) else { return false }
        symbol = atlas
        return true
    }

    func release() {
        body.clear()
        front.clear()
        lens?.layer.removeFromSuperlayer()
        lens = nil
        hasLens = false
    }

    static func liquidPull(_ pull: CGSize, radius: CGFloat, orbitRadius: CGFloat) -> CGSize {
        let distance = hypot(pull.width, pull.height)
        guard distance > 0.01 else { return .zero }
        let factor = radius * 0.55 * tanh(distance / max(1, orbitRadius * 0.55)) / distance
        return CGSize(width: pull.width * factor, height: pull.height * factor)
    }

    static func topClearance(radius: CGFloat, moment: ProfileOrbitMoment) -> CGFloat {
        let pull = liquidPull(moment.pull, radius: radius, orbitRadius: moment.radius)
        let dent = hypot(moment.squash.width, moment.squash.height)
        return radius * (1.2 + 0.18 * dent) + 1.7 * abs(pull.height) + 4
    }

    static func rasterOffset(at position: CGPoint, in view: NSView, scale: CGFloat) -> CGPoint {
        let windowPoint = view.convert(position, to: nil)
        let snapped = CGPoint(x: (windowPoint.x * scale).rounded() / scale,
                              y: (windowPoint.y * scale).rounded() / scale)
        let localPoint = view.convert(snapped, from: nil)
        return CGPoint(x: localPoint.x - position.x, y: localPoint.y - position.y)
    }

    func update(radius: CGFloat, scale: CGFloat, time: Double, moment: ProfileOrbitMoment, stars: [Float], showsLens: Bool, rasterOffset: CGPoint = .zero) {
        let center = CGPoint(x: radius, y: radius)
        let pull = Self.liquidPull(moment.pull, radius: radius, orbitRadius: moment.radius)
        let grow = min(max(moment.grow, 0), 1)
        let halfSide = ((radius * 1.22 + 1.2 * hypot(pull.width, pull.height) + 24) / 8).rounded(.up) * 8
        let frame = CGRect(x: center.x - halfSide + rasterOffset.x, y: center.y - halfSide + rasterOffset.y,
                           width: halfSide * 2, height: halfSide * 2)
        let parameters = ProfileGiftDropLayer.Parameters(
            geometry: SIMD4<Float>(Float(halfSide - rasterOffset.x), Float(halfSide - rasterOffset.y), Float(radius), Float(scale)),
            motion: SIMD4<Float>(Float(time.truncatingRemainder(dividingBy: 3_600)), Float((time * 0.9).truncatingRemainder(dividingBy: 3_600)),
                                 Float(1.05 * (1 - 0.45 * grow) * moment.liquid), Float(0.08 * min(max(-moment.z / 100, 0), 1))),
            pullSquash: SIMD4<Float>(Float(pull.width), Float(pull.height), Float(moment.squash.width), Float(moment.squash.height)),
            tint: SIMD4<Float>(color.x, color.y, color.z, Float(1 + min(max(moment.grow, 0), 1.2))),
            extra: SIMD4<Float>(Float(min(moment.glow, 1.4)), symbol == nil ? 0 : 1, 0, 0)
        )
        body.contentsScale = scale
        front.contentsScale = scale
        body.update(frame: frame, parameters: parameters, stars: stars, symbol: symbol)
        front.update(frame: frame, parameters: parameters, stars: stars, symbol: symbol)

        if showsLens != hasLens {
            hasLens = showsLens
            if showsLens {
                lens = ProfileGiftLens(scale: scale)
                if let lens { host?.insertSublayer(lens.layer, at: 0) }
            } else {
                lens?.layer.removeFromSuperlayer()
                lens = nil
            }
        }
        lens?.update(center: center, bodyFrame: frame, parameters: parameters)
    }
}
