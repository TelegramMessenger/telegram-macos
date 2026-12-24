import Foundation
import Metal
import MetalEngine; import SceneEffectsCore

public struct TextureRegion: Equatable {
    public let texture: MTLTexture
    public let uv: SIMD4<Float>
    public var rect: CGRect
    public let preservesColors: Bool

    public init(texture: MTLTexture, uv: SIMD4<Float>, rect: CGRect, preservesColors: Bool = false) {
        self.texture = texture
        self.uv = uv
        self.rect = rect
        self.preservesColors = preservesColors
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.texture === rhs.texture && lhs.uv == rhs.uv && lhs.rect == rhs.rect && lhs.preservesColors == rhs.preservesColors
    }
}

private var gramDiamondMetalLibraryValue: MTLLibrary?

func gramDiamondMetalLibrary(device: MTLDevice) -> MTLLibrary? {
    if let gramDiamondMetalLibraryValue {
        return gramDiamondMetalLibraryValue
    }

    guard let library = try? device.makeDefaultLibrary(bundle: .module) else {
        return nil
    }

    gramDiamondMetalLibraryValue = library
    return library
}

final class DiamondRenderer: ComputeState {
    struct StarUniforms {
        var projection: DiamondMatrix
        var animation: SIMD4<Float>
        var layout: SIMD4<Float>
        var appearance: SIMD4<Float>
        var tint: SIMD4<Float>
    }
    struct Uniforms {
        var model: DiamondMatrix
        var projection: DiamondMatrix
        var inverseModel: DiamondMatrix
        var parameters: SIMD4<Float>
        var viewport: SIMD4<Float>
        var sparkleShape: SIMD4<Float>
        var sparkleHalo: SIMD4<Float>
        var crownGradient: SIMD4<Float>
        var pavilionGradient: SIMD4<Float>
        var lightSweep: SIMD4<Float>
        var facetProjection: SIMD4<Float>
        var crownSweep: SIMD4<Float>
        var rightCrownSweep: SIMD4<Float>
        var leftCrownSweep: SIMD4<Float>
        var pavilionSweep: SIMD4<Float>
        var rightPavilionSweep: SIMD4<Float>
        var leftPavilionSweep: SIMD4<Float>
        var appearance: SIMD4<Float>
        var referenceCrownFlash: SIMD4<Float>
        var referencePavilionFlash: SIMD4<Float>
        var tint: SIMD4<Float>
    }

    private struct LensUniforms {
        var rect: SIMD4<Float>
        var uv: SIMD4<Float>
        var viewport: SIMD4<Float>
        var parameters: SIMD4<Float>
        var center: SIMD4<Float>
    }

    private struct Lens {
        let pipeline: MTLRenderPipelineState
        let texture: MTLTexture
        var uniforms: LensUniforms
        let edges: [SIMD4<Float>]
    }

    enum Failure: LocalizedError {
        case resource(String)
        var errorDescription: String? {
            switch self {
            case .resource(let name):
                return "Metal resource failure: \(name)."
            }
        }
    }

    let device: MTLDevice
    let sampleCount: Int
    private let sdrPipelines: Pipelines
    private lazy var hdrPipelines: Pipelines? = try? Pipelines(device: self.device, sampleCount: self.sampleCount, pixelFormat: .rgba16Float)
    private let depthState: MTLDepthStencilState
    private let sparkleDepthState: MTLDepthStencilState
    private let vertexBuffer: MTLBuffer
    private let planeBuffer: MTLBuffer
    private let mainSparkleBuffer: MTLBuffer
    private let smallSparkleBuffer: MTLBuffer
    private let streakBuffer: MTLBuffer
    private let streakVertexCount: Int
    private let sparkleAnchorBuffer: MTLBuffer
    private let mainSparkleVertexCount: Int
    private let smallSparkleVertexCount: Int
    private let vertexCount: Int
    private let planeCount: Int
    private let geometry: DiamondGeometry
    private let facetProjection: SIMD4<Float>
    private lazy var referenceHighlights = DiamondSparkleGeometry.Reference(geometry: self.geometry)
    private lazy var whiteReferenceHighlights = DiamondSparkleGeometry.Reference(geometry: self.geometry, appearance: .white)
    private let silhouette: DiamondSilhouette
    private let lensVertices: [SIMD4<Float>]

    private final class Pipelines {
        let device: MTLDevice
        let library: MTLLibrary
        let sampleCount: Int
        let pixelFormat: MTLPixelFormat
        let stone: MTLRenderPipelineState
        let sparkle: MTLRenderPipelineState
        let referenceHighlight: MTLRenderPipelineState

        lazy var stars = try? self.make(vertex: "backgroundStarVertex", fragment: "backgroundStarFragment", blending: true)
        lazy var glass = try? self.make(vertex: "diamondVertex", fragment: "diamondFragment", blending: true)
        lazy var lens = try? self.make(vertex: "diamondVertex", fragment: "diamondLensFragment", blending: true)

        init(device: MTLDevice, sampleCount: Int, pixelFormat: MTLPixelFormat) throws {
            guard let library = gramDiamondMetalLibrary(device: device) else {
                throw Failure.resource("SceneEffects/default.metallib")
            }
            self.device = device
            self.library = library
            self.sampleCount = sampleCount
            self.pixelFormat = pixelFormat
            func make(vertex: String, fragment: String, blending: Bool) throws -> MTLRenderPipelineState {
                return try DiamondRenderer.makePipeline(device: device, library: library, sampleCount: sampleCount,
                    pixelFormat: pixelFormat, vertex: vertex, fragment: fragment, blending: blending)
            }
            self.stone = try make(vertex: "diamondVertex", fragment: "diamondFragment", blending: false)
            self.sparkle = try make(vertex: "sparkleVertex", fragment: "sparkleFragment", blending: true)
            self.referenceHighlight = try make(vertex: "referenceHighlightVertex", fragment: "sparkleFragment", blending: true)
        }

        private func make(vertex: String, fragment: String, blending: Bool) throws -> MTLRenderPipelineState {
            return try DiamondRenderer.makePipeline(device: self.device, library: self.library, sampleCount: self.sampleCount,
                pixelFormat: self.pixelFormat, vertex: vertex, fragment: fragment, blending: blending)
        }
    }

    required convenience init?(device: MTLDevice) {
        do {
            try self.init(device: device, sampleCount: device.supportsTextureSampleCount(4) ? 4 : 1)
        } catch {
            return nil
        }
    }

    private init(device: MTLDevice, sampleCount: Int) throws {
        self.device = device
        self.sampleCount = sampleCount
        let cachedData = DiamondRenderData.load()
        let renderData: DiamondRenderData
        if let cachedData {
            renderData = cachedData
        } else {
            renderData = DiamondRenderData()
            renderData.store()
        }
        let geometry = renderData.geometry
        self.geometry = geometry
        self.facetProjection = renderData.facetProjection
        self.silhouette = renderData.silhouette
        self.lensVertices = renderData.lensVertices
        vertexCount = geometry.vertices.count
        planeCount = geometry.planes.count
        guard let vb = Self.makeBuffer(device, geometry.vertices), let pb = Self.makeBuffer(device, geometry.planes) else { throw Failure.resource("geometry") }
        vertexBuffer = vb
        planeBuffer = pb
        vertexBuffer.label = "GramDiamond • bevelled cut"
        planeBuffer.label = "GramDiamond • optical hull"
        let sparkles = renderData.sparkles
        mainSparkleVertexCount = sparkles.main.count
        smallSparkleVertexCount = sparkles.small.count
        streakVertexCount = sparkles.streakVertices.count
        guard let main = Self.makeBuffer(device, sparkles.main), let small = Self.makeBuffer(device, sparkles.small), let streaks = Self.makeBuffer(device, sparkles.streakVertices) else { throw Failure.resource("sparkle contours") }
        mainSparkleBuffer = main
        smallSparkleBuffer = small
        streakBuffer = streaks
        let anchors = renderData.anchors
        guard let anchorBuffer = Self.makeBuffer(device, anchors) else { throw Failure.resource("sparkle anchors") }
        sparkleAnchorBuffer = anchorBuffer

        self.sdrPipelines = try Pipelines(device: device, sampleCount: sampleCount, pixelFormat: .bgra8Unorm)
        let depth = MTLDepthStencilDescriptor()
        depth.depthCompareFunction = .lessEqual
        depth.isDepthWriteEnabled = true
        guard let ds = device.makeDepthStencilState(descriptor: depth) else { throw Failure.resource("depth") }
        depthState = ds
        depth.isDepthWriteEnabled = false
        depth.depthCompareFunction = .always
        guard let ss = device.makeDepthStencilState(descriptor: depth) else { throw Failure.resource("sparkle depth") }
        sparkleDepthState = ss
    }

    private static func makeBuffer<Element>(_ device: MTLDevice, _ values: [Element]) -> MTLBuffer? {
        return device.makeBuffer(bytes: values, length: values.count * MemoryLayout<Element>.stride, options: .storageModeShared)
    }

    private static func makePipeline(device: MTLDevice, library: MTLLibrary, sampleCount: Int, pixelFormat: MTLPixelFormat,
                                     vertex: String, fragment: String, blending: Bool) throws -> MTLRenderPipelineState {
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.label = "GramDiamond • \(fragment)"
        guard let vertexFunction = library.makeFunction(name: vertex),
              let fragmentFunction = library.makeFunction(name: fragment) else {
            throw Failure.resource("\(vertex) / \(fragment)")
        }
        descriptor.vertexFunction = vertexFunction
        descriptor.fragmentFunction = fragmentFunction
        descriptor.rasterSampleCount = sampleCount
        descriptor.colorAttachments[0].pixelFormat = pixelFormat
        descriptor.depthAttachmentPixelFormat = .depth32Float
        if blending {
            let attachment = descriptor.colorAttachments[0]!
            attachment.isBlendingEnabled = true
            attachment.sourceRGBBlendFactor = .one
            attachment.destinationRGBBlendFactor = .oneMinusSourceAlpha
            attachment.sourceAlphaBlendFactor = .one
            attachment.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        }
        return try device.makeRenderPipelineState(descriptor: descriptor)
    }

    private func lens(source: TextureRegion?, strength: Float, yaw: Float, pipeline: MTLRenderPipelineState?,
                      uniforms: Uniforms, pixelsPerPoint: Float, lightBackground: Bool) -> Lens? {
        guard let source, let pipeline, strength > 0.001, !source.rect.isEmpty, pixelsPerPoint > 0 else { return nil }
        let halfSize = SIMD2(uniforms.viewport.x, uniforms.viewport.y) / (2 * pixelsPerPoint)
        guard let hull = DiamondLensHull(vertices: lensVertices, transform: uniforms.projection * uniforms.model, halfSize: halfSize) else { return nil }
        let rect = source.rect
        return Lens(pipeline: pipeline, texture: source.texture,
            uniforms: LensUniforms(
                rect: SIMD4(Float(rect.minX), Float(rect.minY), Float(rect.width), Float(rect.height)),
                uv: source.uv,
                viewport: SIMD4(uniforms.viewport.x * 0.5, uniforms.viewport.y * 0.5, pixelsPerPoint, Float(hull.edges.count)),
                parameters: SIMD4(min(1, strength), yaw, hull.radius, lightBackground ? 1 : 0),
                center: SIMD4(hull.center.x, hull.center.y, source.preservesColors ? 1 : 0, 0)),
            edges: hull.edges)
    }

    private func uniforms(size: CGSize, time: Float, motion: DiamondMotion, style: DiamondStyle,
                          grow: Float, pixelsPerPoint: Float, reduceMotion: Bool, heldProgress: Float, highlightBoost: Float) -> Uniforms {
        let model = DiamondMath.rotation(x: motion.pitch, y: motion.renderedYaw)
        let horizontalScale: Float = style.widthCompensation
            ? silhouette.horizontalScale(yaw: motion.renderedYaw, pitch: motion.pitch) : 1
        let zoom: Float
        if style.widthPoints > 0 && size.width > 0 && size.height > 0 {
            let aspect = Float(size.width / size.height)
            let base = style.widthPoints * pixelsPerPoint * 1.52 * max(aspect, 1) / Float(size.width)
            zoom = min(2.4, max(0.05, motion.zoom * base * grow))
        } else if style.dragGrow != 1 || grow != 1 {
            zoom = min(2.4, max(0.05, motion.zoom * style.zoom * grow))
        } else {
            zoom = min(1.6, max(0.6, motion.zoom * style.zoom))
        }
        var projection = DiamondMath.projection(aspect: Float(size.width / max(size.height, 1)),
                                               zoom: zoom)
        projection.columns.0.x *= horizontalScale
        var shift = style.growShift * (grow - 1) + style.verticalOffset
        if style.floatAmplitude != 0 && style.floatPeriod > 0 && !reduceMotion {
            shift += style.floatAmplitude * sin(2 * .pi * time / style.floatPeriod) * (1 - heldProgress)
        }
        if shift != 0 && size.height > 0 {
            let dy = -2 * shift * pixelsPerPoint / Float(size.height)
            projection.columns.0.y += dy * projection.columns.0.w
            projection.columns.1.y += dy * projection.columns.1.w
            projection.columns.2.y += dy * projection.columns.2.w
            projection.columns.3.y += dy * projection.columns.3.w
        }
        let animationTime = reduceMotion ? 0 : DiamondEntrance.highlightTime(
            at: time, entrance: style.animationMode == .entrance)
        let sparkle: DiamondSparkleAnimation.State
        let mainSparkle: DiamondSparkleAnimation.MainPlacement
        if style.mainSparkleOnRotation {
            sparkle = motion.rotationSparkle.state
            mainSparkle = DiamondSparkleAnimation.mainPlacement(xAxis: model.columns.0, zAxis: model.columns.2, rotationTriggered: true)
        } else {
            sparkle = DiamondSparkleAnimation.state(time: animationTime, appearance: style.appearance)
            let lookAhead: Float = 1 / 120
            var nextMotion = motion
            nextMotion.step(dt: lookAhead, speed: style.rotationSpeed,
                            reduceMotion: reduceMotion, mode: style.animationMode, time: time + lookAhead, appearance: style.appearance)
            let yawDelta = atan2(sin(nextMotion.yaw - motion.yaw), cos(nextMotion.yaw - motion.yaw))
            let angularSpeed = SIMD2(yawDelta, nextMotion.pitch - motion.pitch).diamondLength / lookAhead
            mainSparkle = DiamondSparkleAnimation.mainPlacement(xAxis: model.columns.0, zAxis: model.columns.2, angularSpeed: angularSpeed)
        }
        let light = DiamondLightAnimation.state(time: animationTime)
        let flashes = style.appearance == .white && style.animationMode == .reference && style.sparkles && !reduceMotion
            ? DiamondReferenceHighlights.facetFlashes(at: animationTime) : (.zero, .zero)
        return Uniforms(model: model,
                        projection: projection,
                        inverseModel: model.transpose,
                        parameters: SIMD4(animationTime, min(1, max(0, style.refraction)), max(0, style.brightness),
                                          style.sparkles && !reduceMotion ? 1 : 0),
                        viewport: SIMD4(Float(size.width), Float(size.height), Float(planeCount), 0),
                        sparkleShape: sparkle.shape,
                        sparkleHalo: SIMD4(sparkle.haloScale, mainSparkle.faceRotation,
                                          horizontalScale, mainSparkle.visibility),
                        crownGradient: light.crown, pavilionGradient: light.pavilion, lightSweep: light.sweep,
                        facetProjection: facetProjection,
                        crownSweep: light.crownSweep, rightCrownSweep: light.rightCrownSweep,
                        leftCrownSweep: light.leftCrownSweep, pavilionSweep: light.pavilionSweep,
                        rightPavilionSweep: light.rightPavilionSweep, leftPavilionSweep: light.leftPavilionSweep,
                        appearance: SIMD4(Float(style.appearance.rawValue), min(1, max(0, style.whiten)), max(0, highlightBoost), 0),
                        referenceCrownFlash: flashes.0, referencePavilionFlash: flashes.1, tint: style.tint)
    }

    func encode(encoder: MTLRenderCommandEncoder, size: CGSize, time: Float, starBursts: [DiamondStarBurst], starOffset: CGPoint, motion: DiamondMotion, style: DiamondStyle, grow: Float, pixelsPerPoint: Float, reduceMotion: Bool, lightBackground: Bool, refractionSource: TextureRegion?, refractionStrength: Float, highlightBoost: Float, colorPixelFormat: MTLPixelFormat) {
        guard let pipelines = colorPixelFormat == .rgba16Float ? self.hdrPipelines : self.sdrPipelines else { return }
        let sparklePipeline = pipelines.sparkle
        let referenceHighlightPipeline = pipelines.referenceHighlight
        var u = uniforms(size: size, time: time, motion: motion, style: style, grow: grow, pixelsPerPoint: pixelsPerPoint,
            reduceMotion: reduceMotion, heldProgress: refractionStrength, highlightBoost: highlightBoost)
        let lens = self.lens(source: refractionSource, strength: refractionStrength, yaw: motion.renderedYaw,
            pipeline: refractionSource == nil ? nil : pipelines.lens, uniforms: u, pixelsPerPoint: pixelsPerPoint, lightBackground: lightBackground)
        let stonePipeline: MTLRenderPipelineState
        if let lens {
            stonePipeline = lens.pipeline
        } else if style.whiten > 0, let glassPipeline = pipelines.glass {
            stonePipeline = glassPipeline
        } else {
            stonePipeline = pipelines.stone
            u.appearance.y = 0
        }
        if style.backgroundStars && style.starOpacity > 0.001 && !reduceMotion, let starPipeline = pipelines.stars {
            let entrance = style.animationMode == .entrance
            let starZoomScale = style.starReferenceSize > 0
                ? style.starReferenceSize * pixelsPerPoint / Float(max(1, min(size.width, size.height)))
                : 1.0
            var stars = StarUniforms(
                projection: DiamondMath.projection(aspect: Float(size.width/max(size.height,1)), zoom: max(0.2, style.starZoom) * starZoomScale, perspective: false),
                animation: SIMD4(0, DiamondEntrance.particleTime(at:time,entrance:entrance),
                                 0, lightBackground ? 1 : 0),
                layout: SIMD4(Float(size.width),Float(size.height),Float(DiamondEntrance.steadyStarCount),0),
                appearance: u.appearance,
                tint: SIMD4(1, min(1, max(0, style.starOpacity)), max(0.05, style.starEmission), max(0.001, style.burstFadeInDuration)))
            stars.appearance.w = style.rightwardStars ? 1 : 0
            stars.projection.columns.3.x += 2 * Float(starOffset.x) * pixelsPerPoint / Float(size.width)
            stars.projection.columns.3.y -= 2 * (style.verticalOffset + Float(starOffset.y)) * pixelsPerPoint / Float(size.height)
            encoder.setCullMode(.none)
            encoder.setDepthStencilState(sparkleDepthState)
            encoder.setRenderPipelineState(starPipeline)
            if style.steadyStars {
                encoder.setVertexBytes(&stars,length:MemoryLayout<StarUniforms>.stride,index:0)
                encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:6,
                    instanceCount:DiamondEntrance.steadyStarCount)
            }
            for burst in starBursts where time >= burst.startTime && time - burst.startTime < DiamondStarBurst.lifetime {
                var burstStars = stars
                if burst.isFromTap {
                    burstStars.projection = DiamondMath.projection(aspect: Float(size.width/max(size.height,1)), zoom: starZoomScale, perspective: false)
                    burstStars.projection.columns.3.x = stars.projection.columns.3.x
                    burstStars.projection.columns.3.y = stars.projection.columns.3.y
                    burstStars.tint.x = 1.6
                    burstStars.tint.z = 0.5
                    burstStars.tint.w = 0.03
                }
                burstStars.animation.x = time - burst.startTime
                burstStars.animation.z = 1
                burstStars.layout.w = Float(burst.seed)
                encoder.setVertexBytes(&burstStars,length:MemoryLayout<StarUniforms>.stride,index:0)
                let count = Int(Float(DiamondEntrance.burstStarCount) * (burst.isFromTap ? 1 : min(1, max(0, style.burstSize))))
                encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:6,
                    instanceCount:max(count, 1),baseInstance:DiamondEntrance.steadyStarCount)
            }
        }
        encoder.setFrontFacing(.counterClockwise)
        encoder.setCullMode(.back)
        encoder.setRenderPipelineState(stonePipeline)
        encoder.setDepthStencilState(depthState)
        encoder.setVertexBuffer(vertexBuffer, offset: 0, index: 0)
        encoder.setVertexBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 1)
        encoder.setVertexBuffer(planeBuffer, offset: 0, index: 2)
        encoder.setFragmentBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 1)
        encoder.setFragmentBuffer(planeBuffer, offset: 0, index: 2)
        if var lens {
            encoder.setFragmentBytes(&lens.uniforms, length: MemoryLayout<LensUniforms>.stride, index: 3)
            if !lens.edges.isEmpty {
                encoder.setFragmentBytes(lens.edges, length: lens.edges.count * MemoryLayout<SIMD4<Float>>.stride, index: 4)
            }
            encoder.setFragmentTexture(lens.texture, index: 0)
        }
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: vertexCount)
        if style.sparkles && !reduceMotion {
            encoder.setCullMode(.none)
            encoder.setRenderPipelineState(sparklePipeline)
            encoder.setDepthStencilState(sparkleDepthState)
            encoder.setVertexBuffer(sparkleAnchorBuffer, offset: 0, index: 3)
            encoder.setVertexBuffer(mainSparkleBuffer, offset: 0, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: mainSparkleVertexCount)
            if style.animationMode == .reference {
                encoder.setRenderPipelineState(referenceHighlightPipeline)
                func draw(_ instances: [DiamondSparkleGeometry.HighlightInstance], buffer: MTLBuffer, vertexCount: Int) {
                    guard !instances.isEmpty else { return }
                    encoder.setVertexBuffer(buffer, offset: 0, index: 0)
                    encoder.setVertexBytes(instances, length: instances.count * MemoryLayout<DiamondSparkleGeometry.HighlightInstance>.stride, index: 3)
                    encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: vertexCount,
                                           instanceCount: instances.count)
                }
                let highlights = style.appearance == .white ? whiteReferenceHighlights : referenceHighlights
                draw(highlights.smallInstances(at: time), buffer: smallSparkleBuffer, vertexCount: smallSparkleVertexCount)
                draw(highlights.streakInstances(at: time), buffer: streakBuffer, vertexCount: streakVertexCount)
            } else {
                encoder.setVertexBuffer(smallSparkleBuffer, offset: 0, index: 0)
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: smallSparkleVertexCount,
                                       instanceCount: 7, baseInstance: 1)
            }
        }
    }
}
