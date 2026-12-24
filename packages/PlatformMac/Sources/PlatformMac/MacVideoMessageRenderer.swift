import CoreImage
import CoreMedia
import CoreVideo
import MetalKit
import PlatformServices

protocol MacVideoMessageDrawing: AnyObject {
    func draw(_ camera: CVPixelBuffer, into output: CVPixelBuffer, planeFrame: Int) -> Bool
}

public final class MacVideoMessageRenderer {
    private let drawing: MacVideoMessageDrawing
    private let pool: CVPixelBufferPool
    private let dimensions: CMVideoDimensions
    private let planeFrameCount: Int
    public let format: CMFormatDescription

    public convenience init?(input: CMFormatDescription, decoration: PlatformVideoMessageDecoration?) {
        let dimensions = CMVideoFormatDescriptionGetDimensions(input)
        guard let drawing: MacVideoMessageDrawing = MacVideoMessageMetal(dimensions: dimensions, decoration: decoration) ?? MacVideoMessageCoreImage(dimensions: dimensions, decoration: decoration) else { return nil }
        self.init(dimensions: dimensions, planeFrameCount: decoration?.planeFrameCount ?? 0, drawing: drawing)
    }

    init?(dimensions: CMVideoDimensions, planeFrameCount: Int, drawing: MacVideoMessageDrawing) {
        let side = min(dimensions.width, dimensions.height)
        guard side >= 16, max(dimensions.width, dimensions.height) <= 4096 else { return nil }
        let attributes: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey: side, kCVPixelBufferHeightKey: side,
            kCVPixelBufferIOSurfacePropertiesKey: [:] as [String: Any], kCVPixelBufferMetalCompatibilityKey: true,
        ]
        var pool: CVPixelBufferPool?, buffer: CVPixelBuffer?, format: CMFormatDescription?
        CVPixelBufferPoolCreate(nil, [kCVPixelBufferPoolMinimumBufferCountKey: 17] as CFDictionary, attributes as CFDictionary, &pool)
        guard let pool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess, let buffer,
              CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: buffer, formatDescriptionOut: &format) == noErr, let format else { return nil }
        (self.drawing, self.pool, self.format, self.dimensions, self.planeFrameCount) = (drawing, pool, format, dimensions, planeFrameCount)
    }

    public static func prepare() { MacVideoMessageMetal.prepare() }

    public func render(_ camera: CVPixelBuffer, decorationFrame: Int) -> CVPixelBuffer? {
        var output: CVPixelBuffer?
        guard CVPixelBufferGetWidth(camera) == Int(dimensions.width), CVPixelBufferGetHeight(camera) == Int(dimensions.height),
              CVPixelBufferPoolCreatePixelBuffer(nil, pool, &output) == kCVReturnSuccess, let output,
              drawing.draw(camera, into: output, planeFrame: planeFrameCount > 0 ? decorationFrame % planeFrameCount : 0) else { return nil }
        return output
    }
}

final class MacVideoMessageMetal: MacVideoMessageDrawing {
    private struct Uniforms {
        var crop: SIMD2<Float>
        var plane: SIMD2<Float>
    }

    private static let source = """
    #include <metal_stdlib>
    using namespace metal;
    struct Uniforms { float2 crop; float2 plane; };
    struct Point { float4 position [[position]]; float2 place; };
    vertex Point videoMessageVertex(uint index [[vertex_id]]) {
        float2 corner = float2(index == 1 ? 2 : 0, index == 2 ? 2 : 0);
        return { float4(corner.x * 2 - 1, 1 - corner.y * 2, 0, 1), corner };
    }
    static float3 over(float4 top, float3 below) { return top.rgb + below * (1 - top.a); }
    fragment float4 videoMessageFragment(Point in [[stage_in]], constant Uniforms &uniforms [[buffer(0)]],
        texture2d<float> camera [[texture(0)]], texture2d<float> watermark [[texture(1)]], texture2d<float> planes [[texture(2)]]) {
        constexpr sampler smooth(filter::linear, mip_filter::linear);
        float2 place = in.place;
        float2 spot = float2(1 - place.x, place.y) * uniforms.crop + (1 - uniforms.crop) / 2;
        float3 picture = camera.sample(smooth, spot, level(0)).rgb;
        float3 surround = camera.sample(smooth, spot, level(5.5)).rgb * 0.25;
        if (uniforms.plane.y > 0) {
            if (all(place >= 0.75)) surround = over(watermark.sample(smooth, (place - 0.75) / 0.25), surround);
            if (place.x < 0.17 && place.y >= 0.83) surround = over(planes.sample(smooth, float2(place.x / 0.17, (uniforms.plane.x + (place.y - 0.83) / 0.17) / uniforms.plane.y)), surround);
        }
        float2 center = (place * 2 - 1) * 0.996;
        float outside = 0;
        for (int corner = 0; corner < 4; corner++) {
            float2 sample = center + float2(corner & 1 ? 0.005 : -0.005, corner & 2 ? 0.005 : -0.005);
            outside += step(1.0, dot(sample, sample)) / 4;
        }
        return float4(mix(picture, surround, outside), 1);
    }
    """

    private static let shared: (device: MTLDevice, queue: MTLCommandQueue, pipeline: MTLRenderPipelineState)? = {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(), let library = try? device.makeLibrary(source: source, options: nil) else { return nil }
        let drawing = MTLRenderPipelineDescriptor()
        drawing.vertexFunction = library.makeFunction(name: "videoMessageVertex")
        drawing.fragmentFunction = library.makeFunction(name: "videoMessageFragment")
        drawing.colorAttachments[0].pixelFormat = .bgra8Unorm
        return (try? device.makeRenderPipelineState(descriptor: drawing)).map { (device, queue, $0) }
    }()

    static func prepare() { _ = shared }

    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private let textures: CVMetalTextureCache
    private let picture: MTLTexture
    private let decoration: (watermark: MTLTexture, planes: MTLTexture, count: Int)?

    init?(dimensions: CMVideoDimensions, decoration: PlatformVideoMessageDecoration?) {
        guard dimensions.width > 0, dimensions.height > 0, let (device, queue, pipeline) = Self.shared else { return nil }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: Int(dimensions.width), height: Int(dimensions.height), mipmapped: true)
        descriptor.storageMode = .private
        descriptor.usage = .shaderRead
        var textures: CVMetalTextureCache?
        CVMetalTextureCacheCreate(nil, nil, device, nil, &textures)
        guard let picture = device.makeTexture(descriptor: descriptor), let textures else { return nil }
        (self.queue, self.pipeline, self.picture, self.textures) = (queue, pipeline, picture, textures)
        let loader = MTKTextureLoader(device: device), options: [MTKTextureLoader.Option: Any] = [.SRGB: false, .origin: MTKTextureLoader.Origin.topLeft]
        self.decoration = decoration.flatMap { decoration in
            guard let mark = decoration.watermark.cgImage, let strip = decoration.planeFrames.cgImage,
                  let watermark = try? loader.newTexture(cgImage: mark, options: options),
                  let planes = try? loader.newTexture(cgImage: strip, options: options) else { return nil }
            return (watermark, planes, decoration.planeFrameCount)
        }
    }

    func draw(_ camera: CVPixelBuffer, into output: CVPixelBuffer, planeFrame: Int) -> Bool {
        guard let source = texture(camera), let target = texture(output), let from = CVMetalTextureGetTexture(source), let to = CVMetalTextureGetTexture(target),
              from.width == picture.width, from.height == picture.height, let commands = queue.makeCommandBuffer(), let copy = commands.makeBlitCommandEncoder() else { return false }
        copy.copy(from: from, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(), sourceSize: MTLSize(width: from.width, height: from.height, depth: 1),
                  to: picture, destinationSlice: 0, destinationLevel: 0, destinationOrigin: MTLOrigin())
        copy.generateMipmaps(for: picture)
        copy.endEncoding()
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = to
        pass.colorAttachments[0].loadAction = .dontCare
        guard let drawing = commands.makeRenderCommandEncoder(descriptor: pass) else { return false }
        let size = SIMD2(Float(from.width), Float(from.height))
        var uniforms = Uniforms(crop: size.min() / size, plane: SIMD2(Float(planeFrame), Float(decoration?.count ?? 0)))
        drawing.setRenderPipelineState(pipeline)
        drawing.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        drawing.setFragmentTextures([picture, decoration?.watermark ?? picture, decoration?.planes ?? picture], range: 0 ..< 3)
        drawing.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        drawing.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        return commands.status == .completed
    }

    private func texture(_ buffer: CVPixelBuffer) -> CVMetalTexture? {
        var texture: CVMetalTexture?
        CVMetalTextureCacheCreateTextureFromImage(nil, textures, buffer, nil, .bgra8Unorm, CVPixelBufferGetWidth(buffer), CVPixelBufferGetHeight(buffer), 0, &texture)
        return texture
    }
}

final class MacVideoMessageCoreImage: MacVideoMessageDrawing {
    private let context = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])
    private let bounds: CGRect
    private let circle: CIImage
    private let watermark: CIImage?
    private let planes: [CIImage]

    init?(dimensions: CMVideoDimensions, decoration: PlatformVideoMessageDecoration?) {
        let side = CGFloat(min(dimensions.width, dimensions.height))
        bounds = CGRect(x: 0, y: 0, width: side, height: side)
        guard let gradient = CIFilter(name: "CIRadialGradient", parameters: [
            kCIInputCenterKey: CIVector(x: side / 2, y: side / 2), "inputRadius0": side / 2 - 1, "inputRadius1": side / 2 + 1, "inputColor0": CIColor.white, "inputColor1": CIColor.black,
        ])?.outputImage else { return nil }
        circle = gradient.cropped(to: bounds)
        func placed(_ image: CGImage, x: CGFloat, part: CGFloat) -> CIImage {
            let scale = side * part / CGFloat(image.width)
            return CIImage(cgImage: image, options: [.colorSpace: NSNull()]).transformed(by: CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: x, ty: 0))
        }
        watermark = decoration?.watermark.cgImage.map { placed($0, x: side * 0.75, part: 0.25) }
        planes = decoration?.planeFrames.cgImage.map { strip in
            (0 ..< (decoration?.planeFrameCount ?? 0)).compactMap { strip.cropping(to: CGRect(x: 0, y: $0 * strip.width, width: strip.width, height: strip.width)) }.map { placed($0, x: 0, part: 0.17) }
        } ?? []
    }

    func draw(_ camera: CVPixelBuffer, into output: CVPixelBuffer, planeFrame: Int) -> Bool {
        let width = CGFloat(CVPixelBufferGetWidth(camera)), height = CGFloat(CVPixelBufferGetHeight(camera))
        let picture = CIImage(cvPixelBuffer: camera, options: [.colorSpace: NSNull()])
            .transformed(by: CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: (width + bounds.width) / 2, ty: (bounds.height - height) / 2))
        let quarter = (0 ..< 3).map { CIVector(x: $0 == 0 ? 0.25 : 0, y: $0 == 1 ? 0.25 : 0, z: $0 == 2 ? 0.25 : 0) }
        var surround = picture.clampedToExtent().applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: bounds.width / 20])
            .applyingFilter("CIColorMatrix", parameters: ["inputRVector": quarter[0], "inputGVector": quarter[1], "inputBVector": quarter[2]])
        if let watermark, planes.indices.contains(planeFrame) { surround = planes[planeFrame].composited(over: watermark.composited(over: surround)) }
        let image = picture.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: surround, kCIInputMaskImageKey: circle])
        context.render(image, to: output, bounds: bounds, colorSpace: nil)
        return true
    }
}
