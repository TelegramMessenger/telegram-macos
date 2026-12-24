import AVFoundation
import CoreImage
import PlatformServices

public extension PlatformPicture {
    func transformed(by transform: CGAffineTransform) -> PlatformPicture {
        transformed(by: AffineTransform(m11: transform.a, m12: transform.b, m21: transform.c, m22: transform.d, tX: transform.tx, tY: transform.ty))
    }
}

private final class MacPicture: PlatformPicture {
    let image: CIImage
    var extent: CGRect { image.extent }

    init(_ image: CIImage) { self.image = image }

    func transformed(by transform: AffineTransform) -> PlatformPicture {
        MacPicture(image.transformed(by: CGAffineTransform(a: transform.m11, b: transform.m12, c: transform.m21, d: transform.m22, tx: transform.tX, ty: transform.tY)))
    }

    func resized(to size: CGSize) -> PlatformPicture {
        guard size != extent.size, extent.width > 0, extent.height > 0 else { return self }
        let scale = size.height / extent.height
        return MacPicture(image.clampedToExtent().applyingFilter("CILanczosScaleTransform", parameters: [
            kCIInputScaleKey: scale, kCIInputAspectRatioKey: size.width / extent.width / scale,
        ]).cropped(to: CGRect(origin: .zero, size: size)))
    }

    func cropped(to rect: CGRect) -> PlatformPicture { MacPicture(image.cropped(to: rect)) }
    func composited(over base: PlatformPicture) -> PlatformPicture { MacPicture(image.composited(over: base.native)) }
    func enhancer() -> PlatformPictureEnhancer? { MacPictureEnhancer(image.autoAdjustmentFilters(options: [.redEye: false])) }
    func applying(_ effect: PlatformPictureEffect) -> PlatformPicture { MacPicture(filtered(effect)) }

    private static let vignetteAndGrain = CIColorKernel(source: """
        float noiseHash(vec2 coord) {
            return sin(dot(coord, vec2(12.9898, 78.233))) * 43758.5453;
        }

        float grainCorner(vec2 lattice, vec2 relative) {
            float permutation = fract(noiseHash(lattice) * 1.3647) * 2.0 - 1.0;
            float seed = noiseHash(vec2(permutation, 0.5 / 256.0));
            vec2 gradient = (fract(vec2(seed, seed * 1.2154)) * 2.0 - 1.0) * 4.0 - 1.0;
            return dot(gradient, relative);
        }

        float grainNoise(vec2 position) {
            vec2 lattice = (floor(position) + 0.5) / 256.0;
            vec2 fraction = fract(position);
            vec2 blend = fraction * fraction * fraction * (fraction * (fraction * 6.0 - 15.0) + 10.0);
            float unit = 1.0 / 256.0;
            float lower = mix(grainCorner(lattice, fraction),
                grainCorner(lattice + vec2(unit, 0.0), fraction - vec2(1.0, 0.0)), blend.x);
            float upper = mix(grainCorner(lattice + vec2(0.0, unit), fraction - vec2(0.0, 1.0)),
                grainCorner(lattice + vec2(unit), fraction - vec2(1.0)), blend.x);
            return mix(lower, upper, blend.y);
        }

        kernel vec4 finishStoryColor(__sample sample, vec2 origin, vec2 size, float vignette, float grain) {
            vec4 pixel = unpremultiply(sample);
            vec3 color = pixel.rgb;
            vec2 position = (destCoord() - origin) / size;
            position.y = 1.0 - position.y;
            vec2 centered = position - 0.5;
            if (abs(vignette) > 0.0) {
                float distance = length(centered) / sqrt(0.5) * 0.7;
                float power = 1.0 / (1.0 - 0.62);
                float curve = distance > 0.5 ? 1.0 - pow(2.0 - 2.0 * distance, power) * 0.5 : pow(2.0 * distance, power) * 0.5;
                float amount = curve * abs(vignette) * 0.645;
                vec3 tone = vignette < 0.0 ? 1.0 - color : color;
                vec3 shaded = pow(clamp(tone, 0.0, 1.0), vec3(1.0 / (1.0 - amount))) * (1.0 - amount * amount);
                color = vignette < 0.0 ? 1.0 - shaded : shaded;
            }
            if (grain > 0.0) {
                float sine = sin(1.425);
                float cosine = cos(1.425);
                vec2 rotated = vec2(centered.x * cosine - centered.y * sine, centered.x * sine + centered.y * cosine) + 0.5;
                float luminance = clamp(dot(color, vec3(0.299, 0.587, 0.114)), 0.0, 1.0);
                float weight = 1.0 - pow(clamp(1.0 - smoothstep(0.0, 0.2, luminance) + luminance, 0.0, 1.0), 4.0);
                color += vec3(grainNoise(rotated * size / 2.3) * weight * grain * 0.04);
            }
            return premultiply(vec4(clamp(color, 0.0, 1.0), pixel.a));
        }
    """)

    private func filtered(_ effect: PlatformPictureEffect) -> CIImage {
        switch effect {
        case let .colorControls(brightness, contrast, saturation):
            return image.applyingFilter("CIColorControls", parameters: [
                kCIInputBrightnessKey: brightness, kCIInputContrastKey: contrast, kCIInputSaturationKey: saturation,
            ])
        case let .temperature(neutral, target):
            return image.applyingFilter("CITemperatureAndTint", parameters: ["inputNeutral": CIVector(x: neutral, y: 0), "inputTargetNeutral": CIVector(x: target, y: 0)])
        case let .highlightShadow(highlights, shadows):
            return image.applyingFilter("CIHighlightShadowAdjust", parameters: ["inputShadowAmount": shadows, "inputHighlightAmount": highlights])
        case let .polynomial(a, b, c, d):
            let curve = CIVector(x: a, y: b, z: c, w: d)
            return image.applyingFilter("CIColorPolynomial", parameters: [
                "inputRedCoefficients": curve, "inputGreenCoefficients": curve, "inputBlueCoefficients": curve,
            ])
        case .encodeSRGB: return image.applyingFilter("CILinearToSRGBToneCurve")
        case .decodeSRGB: return image.applyingFilter("CISRGBToneCurveToLinear")
        case let .colorCube(data, dimension):
            return image.applyingFilter("CIColorCube", parameters: ["inputCubeDimension": dimension, "inputCubeData": data])
        case let .toneCurve(values):
            let points = values.prefix(5).enumerated().map { ("inputPoint\($0)", CIVector(x: CGFloat($0) / 4, y: $1)) }
            return image.applyingFilter("CIToneCurve", parameters: Dictionary(uniqueKeysWithValues: points))
        case let .vignetteAndGrain(vignette, grain):
            guard vignette.isFinite, grain.isFinite else { return .empty() }
            guard vignette != 0 || grain > 0 else { return image }
            guard !extent.isEmpty, !extent.isInfinite else { return .empty() }
            return Self.vignetteAndGrain?.apply(extent: extent, arguments: [
                image, CIVector(x: extent.minX, y: extent.minY), CIVector(x: extent.width, y: extent.height),
                min(1, max(-1, vignette)), min(1, max(0, grain)),
            ]) ?? image
        case let .blur(sigma):
            return image.clampedToExtent().applyingGaussianBlur(sigma: sigma).cropped(to: extent)
        case let .dissolve(target, amount):
            return image.applyingFilter("CIDissolveTransition", parameters: [kCIInputTargetImageKey: target.native, "inputTime": amount])
        case let .maximum(other):
            return image.applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: other.native])
        case let .masked(mask, base, byAlpha):
            return image.applyingFilter(byAlpha ? "CIBlendWithAlphaMask" : "CIBlendWithMask", parameters: [
                kCIInputBackgroundImageKey: base.native, kCIInputMaskImageKey: mask.native,
            ])
        }
    }
}

private extension PlatformPicture {
    var native: CIImage { (self as? MacPicture)?.image ?? CIImage.empty() }
}

private extension PlatformColor {
    var ciColor: CIColor {
        guard space == .sRGB, components.count == 4 else { return CIColor(cgColor: cgColor) }
        return CIColor(red: components[0], green: components[1], blue: components[2], alpha: components[3])
    }
}

private final class MacPictureEnhancer: PlatformPictureEnhancer {
    private let filters: [CIFilter]

    init?(_ filters: [CIFilter]) {
        guard !filters.isEmpty else { return nil }
        self.filters = filters
    }

    func enhance(_ picture: PlatformPicture) -> PlatformPicture {
        MacPicture(filters.reduce(picture.native) { image, filter in
            filter.setValue(image, forKey: kCIInputImageKey)
            return filter.outputImage ?? image
        })
    }
}

private final class MacPictureProgram: PlatformPictureProgram {
    private let kernel: CIColorKernel

    init(_ kernel: CIColorKernel) { self.kernel = kernel }

    func apply(in extent: CGRect, _ arguments: [PlatformPictureArgument]) -> PlatformPicture? {
        kernel.apply(extent: extent, arguments: arguments.map { argument -> Any in
            switch argument {
            case let .picture(picture): return picture.native
            case let .number(value): return value
            case let .vector(values): return values.ciVector
            }
        }).map(MacPicture.init)
    }
}

private extension Array where Element == CGFloat {
    var ciVector: CIVector {
        switch count {
        case 2: return CIVector(x: self[0], y: self[1])
        case 3: return CIVector(x: self[0], y: self[1], z: self[2])
        case 4: return CIVector(x: self[0], y: self[1], z: self[2], w: self[3])
        default: return CIVector(string: "[" + map { "\($0)" }.joined(separator: " ") + "]")
        }
    }
}

final class MacPictureRenderer: PlatformPictureRenderer {
    let context: CIContext
    private var output: (format: CIFormat, space: CGColorSpace)?

    init(managesColor: Bool, keepsIntermediates: Bool = true) {
        var options: [CIContextOption: Any] = managesColor ? [:] : [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()]
        if !keepsIntermediates { options[.cacheIntermediates] = false }
        context = CIContext(options: options)
    }

    init(matching image: CGImage, blendsInLinearLight: Bool) {
        let space = image.colorSpace.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.displayP3)!
        context = CIContext(options: blendsInLinearLight ? [.cacheIntermediates: false] : [.workingColorSpace: space, .cacheIntermediates: false])
        output = (image.bitmapInfo.contains(.floatComponents) ? .RGBAh : .RGBA8, space)
    }

    func image(_ picture: PlatformPicture, in rect: CGRect) -> PlatformImage? {
        if let output, rect.height > 1024, rect == rect.integral { return strips(picture.native, in: rect, format: output.format, space: output.space) }
        return (output.map { context.createCGImage(picture.native, from: rect, format: $0.format, colorSpace: $0.space) } ?? context.createCGImage(picture.native, from: rect)).map { PlatformImage($0) }
    }

    private func strips(_ image: CIImage, in rect: CGRect, format: CIFormat, space: CGColorSpace) -> PlatformImage? {
        let deep = format == .RGBAh, floats = CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder16Little.rawValue
        guard let canvas = CGContext(data: nil, width: Int(rect.width), height: Int(rect.height), bitsPerComponent: deep ? 16 : 8, bytesPerRow: 0,
                                     space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | (deep ? floats : 0)) else { return nil }
        canvas.setBlendMode(.copy)
        for y in stride(from: 0, to: rect.height, by: 256) {
            let strip = CGRect(x: 0, y: y, width: rect.width, height: min(256, rect.height - y))
            let drawn: Bool = autoreleasepool {
                guard let part = context.createCGImage(image, from: strip.offsetBy(dx: rect.minX, dy: rect.minY), format: format, colorSpace: space) else { return false }
                canvas.draw(part, in: strip)
                return true
            }
            guard drawn else { return nil }
        }
        return canvas.makeImage().map { PlatformImage($0) }
    }

    func draw(_ picture: PlatformPicture, into nativeBuffer: AnyObject) -> Bool {
        guard CFGetTypeID(nativeBuffer) == CVPixelBufferGetTypeID() else { return false }
        context.render(picture.native, to: nativeBuffer as! CVPixelBuffer)
        return true
    }
}

final class MacPictures: PlatformPictures {
    private let lock = NSLock()
    private var matched: (space: CGColorSpace?, deep: Bool, linear: Bool, renderer: MacPictureRenderer)?

    static func picture(of buffer: CVPixelBuffer) -> PlatformPicture { MacPicture(CIImage(cvPixelBuffer: buffer)) }
    func picture(ofNative source: AnyObject) -> PlatformPicture? {
        switch CFGetTypeID(source) {
        case CVPixelBufferGetTypeID(): return Self.picture(of: source as! CVPixelBuffer)
        case CGImage.typeID: return MacPicture(CIImage(cgImage: source as! CGImage))
        default: return nil
        }
    }

    func picture(_ image: PlatformImage) -> PlatformPicture { MacPicture(image.cgImage.map { CIImage(cgImage: $0) } ?? CIImage.empty()) }
    func color(_ color: PlatformColor) -> PlatformPicture { MacPicture(CIImage(color: color.ciColor)) }

    func linearGradient(_ colors: (PlatformColor, PlatformColor), from start: CGPoint, to end: CGPoint) -> PlatformPicture {
        generated("CILinearGradient", ["inputPoint0": CIVector(cgPoint: start), "inputPoint1": CIVector(cgPoint: end),
                                       "inputColor0": colors.0.ciColor, "inputColor1": colors.1.ciColor])
    }

    func radialGradient(_ colors: (PlatformColor, PlatformColor), center: CGPoint, radii: (CGFloat, CGFloat)) -> PlatformPicture {
        generated("CIRadialGradient", ["inputCenter": CIVector(cgPoint: center), "inputRadius0": radii.0, "inputRadius1": radii.1,
                                       "inputColor0": colors.0.ciColor, "inputColor1": colors.1.ciColor])
    }

    func roundedRect(_ rect: CGRect, radius: CGFloat, color: PlatformColor) -> PlatformPicture {
        generated("CIRoundedRectangleGenerator", ["inputExtent": CIVector(cgRect: rect), "inputRadius": radius, "inputColor": color.ciColor])
    }

    func program(_ source: String) -> PlatformPictureProgram? { CIColorKernel(source: source).map(MacPictureProgram.init) }
    func renderer(managesColor: Bool, keepsIntermediates: Bool) -> PlatformPictureRenderer { MacPictureRenderer(managesColor: managesColor, keepsIntermediates: keepsIntermediates) }
    func renderer(matching image: PlatformImage, blendsInLinearLight: Bool) -> PlatformPictureRenderer {
        guard let image = image.cgImage else { return MacPictureRenderer(managesColor: true) }
        lock.lock()
        defer { lock.unlock() }
        let deep = image.bitmapInfo.contains(.floatComponents)
        if let matched, matched.space == image.colorSpace, matched.deep == deep, matched.linear == blendsInLinearLight { return matched.renderer }
        let renderer = MacPictureRenderer(matching: image, blendsInLinearLight: blendsInLinearLight)
        matched = (image.colorSpace, deep, blendsInLinearLight, renderer)
        return renderer
    }

    private func generated(_ name: String, _ parameters: [String: Any]) -> PlatformPicture {
        MacPicture(CIFilter(name: name, parameters: parameters)?.outputImage ?? CIImage.empty())
    }
}

public extension AVMutableVideoComposition {
    static func pictures(of asset: AVAsset, renderer: PlatformPictureRenderer? = nil, _ render: @escaping (PlatformPicture, CMTime) -> PlatformPicture) -> AVMutableVideoComposition {
        let context = (renderer as? MacPictureRenderer)?.context
        return AVMutableVideoComposition(asset: asset, applyingCIFiltersWithHandler: { request in
            request.finish(with: render(MacPicture(request.sourceImage), request.compositionTime).native, context: context)
        })
    }
}

public final class MacVideoInstruction: NSObject, AVVideoCompositionInstructionProtocol {
    public typealias Frames = (CMPersistentTrackID) -> PlatformPicture?
    public let timeRange: CMTimeRange
    public let enablePostProcessing = false
    public let containsTweening = true
    public let passthroughTrackID = kCMPersistentTrackID_Invalid
    public let requiredSourceTrackIDs: [NSValue]?
    fileprivate let render: (CMTime, Frames) -> PlatformPicture?

    public init(timeRange: CMTimeRange, trackIDs: [CMPersistentTrackID], render: @escaping (CMTime, Frames) -> PlatformPicture?) {
        (self.timeRange, requiredSourceTrackIDs, self.render) = (timeRange, trackIDs.map { NSNumber(value: $0) }, render)
    }
}

public final class MacVideoCompositor: NSObject, AVVideoCompositing {
    private let context = CIContext()
    private let format = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
    public var sourcePixelBufferAttributes: [String: Any]? { format }
    public var requiredPixelBufferAttributesForRenderContext: [String: Any] { format }

    public func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}

    public func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        guard let instruction = request.videoCompositionInstruction as? MacVideoInstruction, let output = request.renderContext.newPixelBuffer(),
              let picture = instruction.render(request.compositionTime, { request.sourceFrame(byTrackID: $0).map(MacPictures.picture(of:)) }) else {
            return request.finish(with: NSError(domain: "MacVideoCompositor", code: 1))
        }
        context.render(picture.native, to: output, bounds: CGRect(origin: .zero, size: request.renderContext.size), colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        request.finish(withComposedVideoFrame: output)
    }
}
