import Colors; import ImageDecodeXPC
import Foundation
import AVFoundation
import CoreImage
import LoomAppKit
import SwiftSignalKit
import TelegramCore

struct StoryCreationColorSettings: Codable {
    enum Tool: String {
        case enhance, brightness, contrast, saturation, warmth, fade, highlights, shadows, grain, vignette
    }

    enum Channel: String, CaseIterable {
        case all, red, green, blue
    }

    enum TintBand: Int, CaseIterable {
        case shadows, highlights
    }

    struct Tint: Codable {
        var color: UInt32?
        var intensity: Double = 0.5

        var isActive: Bool { color != nil && intensity > 0 }

        func apply(to channel: Double, shift: Int, band: TintBand) -> Double {
            guard isActive, let color else { return channel }
            let component = Double((color >> shift) & 255) / 255
            let value = band == .shadows ? channel : 1 - channel
            let weight = band == .shadows ? component : 1 - component
            let raised = ((-0.003671 * value + 0.3842) * value + 0.3764) * value + 0.2515
            let tinted = min(1, max(0, value + (raised - value) * weight * min(1, intensity) * 2))
            return band == .shadows ? tinted : 1 - tinted
        }
    }

    struct Blur: Codable {
        enum Mode: Int, Codable, CaseIterable {
            case off, radial, linear
        }

        var mode: Mode = .off
        var intensity: CGFloat = 0.5
        var position = CGPoint(x: 0.5, y: 0.5)
        var size: CGFloat = 0.24
        var falloff: CGFloat = 0.12
        var rotation: CGFloat = 0

        var isActive: Bool { mode != .off && intensity > 0 }

        func apply(to image: CIImage) -> CIImage {
            let bounds = image.extent
            guard isActive, bounds.width > 0, bounds.height > 0 else { return image }
            let y = bounds.minY + bounds.height * position.y
            let center = CGPoint(x: bounds.minX + bounds.width * position.x, y: bounds.maxY - (y - bounds.minY))
            let radius = max(0.01, size) * bounds.width
            let inner = radius * min(0.98, max(0, falloff))
            let mask: CIImage
            if mode == .radial {
                guard let radial = CIFilter(name: "CIRadialGradient", parameters: [
                    "inputCenter": CIVector(cgPoint: center), "inputRadius0": inner, "inputRadius1": radius,
                    "inputColor0": CIColor.black, "inputColor1": CIColor.white,
                ])?.outputImage else { return image }
                mask = radial
            } else {
                let normal = CGPoint(x: -sin(rotation), y: -cos(rotation))
                let sides = [CGFloat(-1), 1].compactMap { sign -> CIImage? in
                    CIFilter(name: "CILinearGradient", parameters: [
                        "inputPoint0": CIVector(x: center.x + normal.x * inner * sign, y: center.y + normal.y * inner * sign),
                        "inputPoint1": CIVector(x: center.x + normal.x * radius * sign, y: center.y + normal.y * radius * sign),
                        "inputColor0": CIColor.black, "inputColor1": CIColor.white,
                    ])?.outputImage
                }
                guard sides.count == 2 else { return image }
                mask = sides[0].applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: sides[1]])
            }
            let curve = CIVector(x: 0, y: 0, z: 3, w: -2)
            let feathered = mask.cropped(to: bounds).applyingFilter("CIColorPolynomial", parameters: [
                "inputRedCoefficients": curve, "inputGreenCoefficients": curve, "inputBlueCoefficients": curve,
            ])
            let sigma = (4 + min(1, intensity) * 26).rounded() * bounds.width / 1080
            let blurred = image.clampedToExtent().applyingGaussianBlur(sigma: sigma).cropped(to: bounds)
            return blurred.applyingFilter("CIBlendWithMask", parameters: [
                kCIInputBackgroundImageKey: image, kCIInputMaskImageKey: feathered,
            ]).cropped(to: bounds)
        }
    }

    static let identity: [Double] = [0, 0.25, 0.5, 0.75, 1]
    var values: [String: Double] = [:]
    var curves: [String: [Double]] = [:]
    var shadowsTint: Tint?
    var highlightsTint: Tint?
    var blur: Blur?

    func tint(_ band: TintBand) -> Tint {
        (band == .shadows ? shadowsTint : highlightsTint) ?? .init()
    }

    mutating func setTint(_ tint: Tint, for band: TintBand) {
        switch band {
        case .shadows: shadowsTint = tint
        case .highlights: highlightsTint = tint
        }
    }

    static func colorCube(_ tables: [[Float]], dimension: Int) -> Data {
        var bytes = [UInt8](repeating: 0, count: dimension * dimension * dimension * 16)
        var offset = 0
        func put(_ value: Float) {
            let bits = value.bitPattern
            bytes[offset] = UInt8(truncatingIfNeeded: bits)
            bytes[offset + 1] = UInt8(truncatingIfNeeded: bits >> 8)
            bytes[offset + 2] = UInt8(truncatingIfNeeded: bits >> 16)
            bytes[offset + 3] = UInt8(truncatingIfNeeded: bits >> 24)
            offset += 4
        }
        for blue in 0 ..< dimension {
            for green in 0 ..< dimension {
                for red in 0 ..< dimension {
                    put(tables[0][red])
                    put(tables[1][green])
                    put(tables[2][blue])
                    put(1)
                }
            }
        }
        return Data(bytes)
    }

    func value(_ tool: Tool) -> Double { values[tool.rawValue] ?? 0 }

    private static let finishingKernel = CIColorKernel(source: """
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

    func transform(allowGrain: Bool = true) -> (CIImage) -> CIImage {
        let channels = [Channel.red, .green, .blue].map { curves[$0.rawValue] ?? Self.identity }
        let cube: Data?
        let dimension = 16
        if channels.allSatisfy({ $0 == Self.identity || $0.count != 5 }) {
            cube = nil
        } else {
            let tables = channels.map { points in
                let points = points.count == 5 ? points : Self.identity
                return (0 ..< dimension).map { index -> Float in
                    let coordinate = Double(index) / Double(dimension - 1) * 4
                    let lower = min(3, Int(coordinate))
                    let fraction = coordinate - Double(lower)
                    return Float(points[lower] + (points[lower + 1] - points[lower]) * fraction)
                }
            }
            cube = Self.colorCube(tables, dimension: dimension)
        }
        let shadows = tint(.shadows)
        let highlights = tint(.highlights)
        let tintCube: Data?
        if shadows.isActive || highlights.isActive {
            let tables = [16, 8, 0].map { shift in
                (0 ..< dimension).map { index -> Float in
                    let channel = Double(index) / Double(dimension - 1)
                    let shaded = shadows.apply(to: channel, shift: shift, band: .shadows)
                    return Float(highlights.apply(to: shaded, shift: shift, band: .highlights))
                }
            }
            tintCube = Self.colorCube(tables, dimension: dimension)
        } else {
            tintCube = nil
        }
        let master = curves[Channel.all.rawValue]
        let fade = min(1, max(0, value(.fade))) * 0.9
        let fadeCurve = CIVector(x: 0.2878 * fade, y: 1 - 1.1603 * fade, z: 1.708 * fade, w: -0.9772 * fade)
        let vignette = min(1, max(-1, value(.vignette)))
        let grain = allowGrain ? min(1, max(0, value(.grain))) : 0
        return { image in
            var image = image
            let brightness = value(.brightness)
            let contrast = value(.contrast)
            let saturation = value(.saturation)
            if brightness != 0 || contrast != 0 || saturation != 0 {
                image = image.applyingFilter("CIColorControls", parameters: [
                    kCIInputBrightnessKey: brightness * 0.4,
                    kCIInputContrastKey: 1 + contrast * 0.7,
                    kCIInputSaturationKey: 1 + saturation
                ])
            }
            if value(.warmth) != 0 {
                image = image.applyingFilter("CITemperatureAndTint", parameters: [
                    "inputNeutral": CIVector(x: 6500, y: 0),
                    "inputTargetNeutral": CIVector(x: 6500 - value(.warmth) * 2300, y: 0)
                ])
            }
            if value(.shadows) != 0 || value(.highlights) != 0 {
                image = image.applyingFilter("CIHighlightShadowAdjust", parameters: [
                    "inputShadowAmount": value(.shadows),
                    "inputHighlightAmount": 1 + value(.highlights)
                ])
            }
            if fade > 0 {
                image = image.applyingFilter("CILinearToSRGBToneCurve").applyingFilter("CIColorPolynomial", parameters: [
                    "inputRedCoefficients": fadeCurve, "inputGreenCoefficients": fadeCurve, "inputBlueCoefficients": fadeCurve,
                ]).applyingFilter("CISRGBToneCurveToLinear")
            }
            if let tintCube {
                image = image.applyingFilter("CILinearToSRGBToneCurve")
                    .applyingFilter("CIColorCube", parameters: ["inputCubeDimension": dimension, "inputCubeData": tintCube])
                    .applyingFilter("CISRGBToneCurveToLinear")
            }
            if let master, master.count == 5, master != Self.identity {
                let points = Dictionary(uniqueKeysWithValues: master.enumerated().map { index, y in
                    ("inputPoint\(index)", CIVector(x: CGFloat(index) / 4, y: y))
                })
                image = image.applyingFilter("CIToneCurve", parameters: points)
            }
            if let cube {
                image = image.applyingFilter("CIColorCube", parameters: ["inputCubeDimension": dimension, "inputCubeData": cube])
            }
            if (vignette != 0 || grain > 0), let finished = Self.finishingKernel?.apply(extent: image.extent, arguments: [
                image.applyingFilter("CILinearToSRGBToneCurve"), CIVector(cgPoint: image.extent.origin),
                CIVector(x: image.extent.width, y: image.extent.height), vignette, grain,
            ]) {
                image = finished.applyingFilter("CISRGBToneCurveToLinear")
            }
            return blur?.apply(to: image) ?? image
        }
    }
}

struct StoryCreationFraming: Codable {
    var angle: CGFloat
    private let landscapeFit: Bool?
    private let top: UInt32
    private let bottom: UInt32

    var fitsLandscape: Bool { landscapeFit == true }
    var hasBackdrop: Bool { fitsLandscape || angle != 0 }

    static func forImport(_ poster: CGImage) -> Self? {
        guard poster.width >= poster.height else { return nil }
        return Self(angle: 0, source: poster, landscapeFit: true)
    }

    static func forVideoImport(_ url: URL) -> Self? {
        let asset = AVURLAsset(url: url)
        guard let track = asset.tracks(withMediaType: .video).first else { return nil }
        let size = CGRect(origin: .zero, size: track.naturalSize).applying(track.preferredTransform).standardized.size
        guard size.width >= size.height, let poster = StoryCreationRendering.videoPreview(asset) else { return nil }
        return forImport(poster)
    }

    init(angle: CGFloat, source: CGImage, landscapeFit: Bool? = nil) {
        self.angle = angle
        self.landscapeFit = landscapeFit
        let bytes = PlatformImage(source).pixels(width: 5, height: 5, colorSpace: .sRGB).map { [UInt8]($0.premultipliedRGBA) }
        func rgb(row: Int) -> UInt32 {
            let start = (row * 5 + 2) * 4
            return (bytes?[start ..< start + 3] ?? []).reduce(UInt32(0)) { sum, byte in sum << 8 | UInt32(byte) }
        }
        (top, bottom) = (rgb(row: 0), rgb(row: 4))
    }

    private static func color(_ rgb: UInt32) -> CIColor {
        CIColor(red: CGFloat((rgb >> 16) & 255) / 255, green: CGFloat((rgb >> 8) & 255) / 255, blue: CGFloat(rgb & 255) / 255)
    }

    func gradient(in bounds: CGRect) -> CIImage {
        let filter = CIFilter(name: "CILinearGradient", parameters: [
            "inputPoint0": CIVector(x: 0, y: bounds.minY),
            "inputPoint1": CIVector(x: 0, y: bounds.maxY),
            "inputColor0": Self.color(bottom),
            "inputColor1": Self.color(top),
        ])
        return (filter?.outputImage ?? CIImage(color: .black)).cropped(to: bounds)
    }
}

enum StoryDualCameraCorner: Int {
    case topRight, topLeft, bottomRight, bottomLeft

    func placement(in size: CGSize) -> StoryCreationVideoNote.Placement {
        guard size.width > 0, size.height > 0 else { return .init() }
        let left = self == .topLeft || self == .bottomLeft
        let bottom = self == .bottomLeft || self == .bottomRight
        let x = 267.0 / 1080.0
        let y = size.width / size.height * 438.0 / 1080.0
        return StoryCreationVideoNote.Placement(center: CGPoint(x: left ? x : 1 - x, y: bottom ? 1 - y : y), widthFraction: 160.0 / 393.0)
    }
}

enum StoryDualCameraMotion {
    static let duration = 0.5
    static let spring: [CGFloat] = [0, 0.1123, 0.316, 0.5104, 0.665, 0.7777, 0.8558, 0.908, 0.942,
                                   0.9639, 0.9777, 0.9863, 0.9917, 0.9949, 0.9969, 0.9982, 1]

    static func progress(_ time: Double) -> CGFloat {
        let index = max(0, min(1, time / duration)) * Double(spring.count - 1)
        let lower = Int(index)
        let upper = min(spring.count - 1, lower + 1)
        return spring[lower] + (spring[upper] - spring[lower]) * CGFloat(index - Double(lower))
    }
}

struct StoryDualCameraVideo: Codable, Equatable {
    let mainZoom: StoryCaptureZoom
    let insetZoom: StoryCaptureZoom
    var swaps: [Double] = []
    var showsInset = true

    func transition(at time: Double) -> (swapped: Bool, elapsed: Double) {
        var lower = 0
        var upper = swaps.count
        while lower < upper {
            let middle = lower + (upper - lower) / 2
            if swaps[middle] <= time {
                lower = middle + 1
            } else {
                upper = middle
            }
        }
        guard lower > 0 else { return (false, StoryDualCameraMotion.duration) }
        let start = swaps[lower - 1]
        return (!lower.isMultiple(of: 2), start == 0 ? StoryDualCameraMotion.duration : time - start)
    }

    func composite(main: CIImage, inset: CIImage?, at time: Double, placement: StoryCreationVideoNote.Placement, size: CGSize,
                   backgroundFrame: (CIImage) -> CIImage, foregroundFrame: (CIImage) -> CIImage) -> CIImage {
        let bounds = CGRect(origin: .zero, size: size)
        guard showsInset, let inset else { return backgroundFrame(main) }
        let transition = transition(at: time)
        let background = transition.swapped ? inset : main
        let foreground = transition.swapped ? main : inset
        let progress = StoryDualCameraMotion.progress(transition.elapsed)
        if progress >= 1 {
            let frame = StoryCreationVideoNote.Frame(image: foregroundFrame(foreground), placement: placement)
            return frame.composited(over: backgroundFrame(background))
        }

        let topDown = placement.frame(in: size)
        let circle = CGRect(x: topDown.minX, y: bounds.maxY - topDown.maxY, width: topDown.width, height: topDown.height)
        let growing = CGRect(x: circle.minX * (1 - progress), y: circle.minY * (1 - progress),
                             width: circle.width + (bounds.width - circle.width) * progress,
                             height: circle.height + (bounds.height - circle.height) * progress)
        let existing = backgroundFrame(foreground)
        let expansion = Self.overlay(backgroundFrame(background), on: existing, in: growing, radius: circle.width / 2 * (1 - progress), alpha: 1)
        let pop = max(0.01, progress)
        let radius = circle.width / 2 * pop
        let appearing = CGRect(x: circle.midX - radius, y: circle.midY - radius, width: 2 * radius, height: 2 * radius)
        return Self.overlay(foregroundFrame(foreground), on: expansion, in: appearing, radius: radius,
                            alpha: min(1, transition.elapsed / 0.2), rotation: placement.rotation ?? 0)
    }

    static func fill(_ image: CIImage, in rect: CGRect, rotation: CGFloat = 0) -> CIImage {
        let scale = max(rect.width / image.extent.width, rect.height / image.extent.height)
        let transform = CGAffineTransform(translationX: rect.midX, y: rect.midY)
            .rotated(by: rotation.isFinite ? -rotation : 0)
            .scaledBy(x: scale, y: scale)
            .translatedBy(x: -image.extent.midX, y: -image.extent.midY)
        return image.transformed(by: transform).cropped(to: rect)
    }

    private static func overlay(_ source: CIImage, on base: CIImage, in rect: CGRect, radius: CGFloat, alpha: CGFloat, rotation: CGFloat = 0) -> CIImage {
        let filter = CIFilter(name: "CIRoundedRectangleGenerator", parameters: [
            "inputExtent": CIVector(cgRect: rect), "inputRadius": radius,
            "inputColor": CIColor(red: 1, green: 1, blue: 1, alpha: alpha),
        ])
        guard let mask = filter?.outputImage else { return base }
        return fill(source, in: rect, rotation: rotation).applyingFilter("CIBlendWithAlphaMask", parameters: [
            kCIInputBackgroundImageKey: base, kCIInputMaskImageKey: mask,
        ]).cropped(to: base.extent)
    }
}

struct StoryRecordedSegment {
    let file: StoryDraftFile
    let zoom: StoryCaptureZoom
}

struct StoryCaptureZoom: Codable, Equatable {
    private struct Sample: Codable, Equatable {
        let time: Double
        let factor: CGFloat
    }

    private var samples: [Sample]

    init(factor: CGFloat = 1, at time: Double = 0) {
        samples = [Sample(time: time.isFinite ? time : 0, factor: Self.clamped(factor))]
    }

    var needsRendering: Bool { samples.contains { $0.factor > 1 } }

    private static func clamped(_ factor: CGFloat) -> CGFloat {
        factor.isFinite ? min(4, max(1, factor)) : 1
    }

    mutating func record(_ factor: CGFloat, at time: Double) {
        guard time.isFinite, let last = samples.last, time >= last.time else { return }
        let factor = Self.clamped(factor)
        guard factor != last.factor else { return }
        let sample = Sample(time: time, factor: factor)
        if time == last.time {
            samples[samples.count - 1] = sample
        } else {
            samples.append(sample)
        }
    }

    func factor(at time: Double) -> CGFloat {
        var lower = 0
        var upper = samples.count
        while lower < upper {
            let index = lower + (upper - lower) / 2
            if samples[index].time <= time {
                lower = index + 1
            } else {
                upper = index
            }
        }
        return samples.isEmpty ? 1 : Self.clamped(samples[max(0, lower - 1)].factor)
    }

    func starting(at time: Double) -> Self {
        var result = Self(factor: factor(at: time))
        for sample in samples where sample.time > time {
            result.record(sample.factor, at: sample.time - time)
        }
        return result
    }

    func frame(_ image: CIImage, at time: Double) -> CIImage {
        let factor = factor(at: time)
        guard factor > 1 else { return image }
        let bounds = image.extent
        let transform = CGAffineTransform(a: factor, b: 0, c: 0, d: factor,
                                          tx: bounds.midX * (1 - factor), ty: bounds.midY * (1 - factor))
        return image.transformed(by: transform).cropped(to: bounds)
    }
}

struct StoryCollageVideoCell {
    let frame: CGRect
    var trackId: CMPersistentTrackID?
    let transform: CGAffineTransform
    let poster: CIImage
    let framing: StoryCollageFraming

    init(frame: CGRect, trackId: CMPersistentTrackID?, transform: CGAffineTransform, poster: CGImage, framing: StoryCollageFraming) {
        self.frame = frame
        self.trackId = trackId
        self.transform = transform
        self.poster = .init(cgImage: poster)
        self.framing = framing
    }

    var frozen: Self {
        var cell = self
        cell.trackId = nil
        return cell
    }
}

enum StoryCreationRendering {
    static let aspectRatio: CGFloat = 9.0 / 16.0
    static let maximumVideoDuration: Double = 60
    private static let queue = Queue(name: "StoryCreationRendering")
    private static let imageContext = CIContext()

    private static func photoFrame(_ image: CGImage, size: CGSize? = nil) -> CIImage {
        let frame = CIImage(cgImage: image)
        guard let size else { return frame }
        return frame.transformed(by: CGAffineTransform(scaleX: size.width / CGFloat(image.width), y: size.height / CGFloat(image.height)))
    }

    static func renderPhoto(_ image: CGImage, to buffer: CVPixelBuffer) {
        let size = CGSize(width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer))
        imageContext.render(photoFrame(image, size: size), to: buffer)
    }

    static func readPhoto(_ url: URL, maximumPixelSize: Int = 4096, client: ImageDecodeClient = .shared) -> CGImage? {
        guard let data = isolatedImageData(contentsOf: url) else { return nil }
        return isolatedCGImage(data: data, maxPixelSize: maximumPixelSize, client: client, preservingSourceColorSpace: true)
    }

    static func photo(_ image: CGImage, adjustments: StoryCreationDrafts.Adjustments, note: StoryCreationVideoNote.Frame? = nil) -> CGImage? {
        let input = photoFrame(image)
        let crop = cropRect(in: input.extent.size, zoom: adjustments.zoom, offset: adjustments.offset, fitsLandscape: adjustments.framing?.fitsLandscape == true)
        let scale = min(1, 1080 / crop.width)
        let bounds = CGRect(origin: .zero, size: CGSize(width: crop.width * scale, height: crop.height * scale)).integral
        let adjusted = enhanced(input, amount: adjustments.enhance)
        let backdrop = adjustments.framing.flatMap { $0.hasBackdrop ? $0.gradient(in: bounds) : nil }
        var output = framed(adjustments.colors?.transform()(adjusted) ?? adjusted, crop: crop, scale: scale, angle: adjustments.framing?.angle ?? 0, backdrop: backdrop)
        if let note {
            output = note.composited(over: output)
        }
        output = adjustments.link?.exportOverlay(size: bounds.size)?.composited(over: output) ?? output
        return imageContext.createCGImage(output, from: bounds)
    }

    static func notePlacementPreview(_ image: CGImage, adjustments: StoryCreationDrafts.Adjustments,
                                     canvas: (any StoryCanvasEdits)?, time: Double) -> ((StoryCreationVideoNote.Frame) -> CGImage?)? {
        var framing = adjustments
        framing.link = nil
        guard let framed = photo(image, adjustments: framing) else { return nil }
        let base = photoFrame(framed)
        let linkLayer = adjustments.link?.exportOverlay(size: base.extent.size)
        let canvasLayer = canvas?.videoOverlay(size: base.extent.size)?(time).map { photoFrame($0) }
        let overlay = canvasLayer.map { layer in linkLayer.map { layer.composited(over: $0) } ?? layer } ?? linkLayer
        return { note in
            let media = note.composited(over: base)
            return imageContext.createCGImage(overlay?.composited(over: media) ?? media, from: base.extent)
        }
    }

    static func blurredPreview(_ image: CGImage) -> CGImage? {
        let source = photoFrame(image)
        let scale = 48 / max(source.extent.width, source.extent.height)
        let small = source.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let blur = small.clampedToExtent().applyingGaussianBlur(sigma: 4).cropped(to: small.extent)
        return imageContext.createCGImage(blur, from: small.extent)
    }

    static func videoPreview(_ asset: AVAsset, at time: Double = 0, composition: AVVideoComposition? = nil) -> CGImage? {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = composition == nil
        generator.videoComposition = composition
        generator.maximumSize = CGSize(width: 1080, height: 1920)
        generator.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 30)
        generator.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 30)
        return try? generator.copyCGImage(at: CMTime(seconds: time, preferredTimescale: 600), actualTime: nil)
    }

    static func dualCameraNote(main: AVAsset, inset: StoryDraftFile, offset: Double, corner: StoryDualCameraCorner, video: StoryDualCameraVideo) -> StoryCreationVideoNote? {
        guard offset.isFinite, let baseTrack = main.tracks(withMediaType: .video).first else { return nil }
        let insetAsset = AVURLAsset(url: inset.url)
        guard let insetTrack = insetAsset.tracks(withMediaType: .video).first else { return nil }
        let duration = insetTrack.timeRange.duration.seconds
        let start = baseTrack.timeRange.start.seconds + max(0, offset)
        let timing = StoryCreationVideoNote.Timing(start: start, duration: duration, trimStart: max(0, -offset), trimEnd: duration,
            placement: corner.placement(in: CGSize(width: 9, height: 16)), dualVideo: video)
        return timing.isValid && timing.start < baseTrack.timeRange.end.seconds ? StoryCreationVideoNote(file: inset, timing: timing) : nil
    }

    static func renderCaptureZoom(_ file: StoryDraftFile, zoom: StoryCaptureZoom) -> Signal<StoryDraftFile?, NoError> {
        return Signal { subscriber in
            guard zoom.needsRendering else {
                subscriber.putNext(file)
                subscriber.putCompletion()
                return EmptyDisposable
            }
            let asset = AVURLAsset(url: file.url)
            guard let track = asset.tracks(withMediaType: .video).first, let export = cameraExport(asset) else {
                subscriber.putNext(nil)
                subscriber.putCompletion()
                return EmptyDisposable
            }
            let videoStart = track.timeRange.start.seconds
            export.videoComposition = AVMutableVideoComposition(asset: asset, applyingCIFiltersWithHandler: { request in
                let time = request.compositionTime.seconds - videoStart
                request.finish(with: zoom.frame(request.sourceImage, at: time), context: nil)
            })
            return runExport(export, fileType: .mov, retaining: file, subscriber: subscriber) { $0 }
        } |> runOn(queue)
    }

    static func joinCameraSegments(_ segments: [StoryRecordedSegment]) -> Signal<StoryDraftFile?, NoError> {
        return Signal { subscriber in
            guard let (asset, composition) = cameraSegmentComposition(segments), let export = cameraExport(asset) else {
                subscriber.putNext(nil)
                subscriber.putCompletion()
                return EmptyDisposable
            }
            export.videoComposition = composition
            return runExport(export, fileType: .mov, retaining: segments, subscriber: subscriber) { $0 }
        } |> runOn(queue)
    }

    private static func cameraExport(_ asset: AVAsset) -> AVAssetExportSession? {
        guard let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality),
              export.supportedFileTypes.contains(.mov) else { return nil }
        return export
    }

    private static func runExport<Output>(_ export: AVAssetExportSession, fileType: AVFileType, retaining sources: Any,
                                          subscriber: Subscriber<Output?, NoError>, output: @escaping (StoryDraftFile) -> Output?) -> Disposable {
        let suffix = fileType == .mov ? "mov" : "mp4"
        let file = StoryDraftFile.temporary(suffix)
        export.outputURL = file.url
        export.outputFileType = fileType
        export.exportAsynchronously {
            subscriber.putNext(export.status == .completed ? output(file) : nil)
            subscriber.putCompletion()
            _ = sources
        }
        return ActionDisposable { export.cancelExport() }
    }

    private static func cameraSegmentComposition(_ segments: [StoryRecordedSegment]) -> (AVComposition, AVVideoComposition)? {
        struct Part {
            let start: CMTime
            let end: CMTime
            let transform: CGAffineTransform
            let zoom: StoryCaptureZoom
        }
        let asset = AVMutableComposition()
        guard let video = asset.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              let audio = asset.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { return nil }
        let maximum = CMTime(seconds: maximumVideoDuration, preferredTimescale: 600)
        var size: CGSize?
        var cursor = CMTime.zero
        var parts: [Part] = []
        do {
            for segment in segments {
                let source = AVURLAsset(url: segment.file.url)
                guard let track = source.tracks(withMediaType: .video).first else { return nil }
                let duration = min(track.timeRange.duration, maximum - cursor)
                guard duration > .zero else { break }
                let range = CMTimeRange(start: track.timeRange.start, duration: duration)
                try video.insertTimeRange(range, of: track, at: cursor)
                if let sourceAudio = source.tracks(withMediaType: .audio).first {
                    let overlap = CMTimeRangeGetIntersection(range, otherRange: sourceAudio.timeRange)
                    if overlap.duration > .zero {
                        try audio.insertTimeRange(overlap, of: sourceAudio, at: cursor + (overlap.start - range.start))
                    }
                }
                let end = cursor + duration
                parts.append(Part(start: cursor, end: end, transform: track.preferredTransform, zoom: segment.zoom))
                if size == nil {
                    let oriented = CGRect(origin: .zero, size: track.naturalSize).applying(track.preferredTransform).standardized.size
                    let crop = cropRect(in: oriented, zoom: 1, offset: .zero)
                    size = videoSize(cappedWidth: min(1080, crop.width))
                }
                cursor = end
            }
        } catch {
            return nil
        }
        guard let size, let last = parts.last else { return nil }
        if audio.segments.isEmpty {
            asset.removeTrack(audio)
        }
        let timeline = parts
        let composition = AVMutableVideoComposition(asset: asset, applyingCIFiltersWithHandler: { request in
            let part = timeline.first { request.compositionTime < $0.end } ?? last
            let oriented = request.sourceImage.transformed(by: part.transform)
            let zoomed = part.zoom.frame(oriented, at: (request.compositionTime - part.start).seconds)
            let bounds = zoomed.extent
            let crop = cropRect(in: bounds.size, zoom: 1, offset: .zero).offsetBy(dx: bounds.minX, dy: bounds.minY)
            request.finish(with: framed(zoomed, crop: crop, scale: size.width / crop.width, angle: 0, backdrop: nil), context: nil)
        })
        composition.renderSize = size
        return (asset, composition)
    }

    static func videoRange(duration: Double, start: Double?, end: Double?) -> ClosedRange<Double> {
        let available = max(0, duration.isFinite ? duration : 0)
        let lower = min(max(0, start ?? 0), max(0, available - 0.01))
        let upper = max(min(available, lower + 0.01), min(available, lower + maximumVideoDuration, end ?? available))
        return lower ... upper
    }

    static func videoComposition(asset: AVAsset, adjustments: StoryCreationDrafts.Adjustments, canvas: (any StoryCanvasEdits)? = nil, timeOffset: Double = 0) -> AVVideoComposition? {
        guard let track = asset.tracks(withMediaType: .video).first else { return nil }
        let size = CGRect(origin: .zero, size: track.naturalSize).applying(track.preferredTransform).standardized.size
        guard let processor = videoFrameProcessor(size: size, adjustments: adjustments, canvas: canvas) else { return nil }
        let composition = AVMutableVideoComposition(asset: asset, applyingCIFiltersWithHandler: { request in
            request.finish(with: processor.render(request.sourceImage, request.compositionTime.seconds + timeOffset, nil), context: nil)
        })
        composition.renderSize = processor.size
        return composition
    }

    struct VideoFrameProcessor {
        let size: CGSize
        let background: (CIImage) -> CIImage
        let effects: (CIImage) -> CIImage
        let finish: (CIImage, Double) -> CIImage

        func render(_ source: CIImage, _ time: Double, _ note: StoryCreationVideoNote.Frame?) -> CIImage {
            let frame = background(source)
            return finish(note?.composited(over: frame) ?? frame, time)
        }

        func collageInstruction(range: CMTimeRange, cells: [StoryCollageVideoCell],
                                note: (trackId: CMPersistentTrackID, transform: CGAffineTransform, placement: StoryCreationVideoNote.Placement)?,
                                offset: Double) -> StoryVideoInstruction {
            let trackIDs = cells.compactMap(\.trackId) + (note.map { [$0.trackId] } ?? [])
            return StoryVideoInstruction(timeRange: range, trackIDs: trackIDs) { request, _ in
                var result = CIImage(color: .black).cropped(to: CGRect(origin: .zero, size: StoryVideoCollage.size))
                for cell in cells {
                    let image = cell.trackId.flatMap { request.sourceFrame(byTrackID: $0) }
                        .map { CIImage(cvPixelBuffer: $0).transformed(by: cell.transform) } ?? cell.poster
                    let extent = image.extent
                    guard extent.width > 0, extent.height > 0 else { continue }
                    let display = cell.framing.imageFrame(size: extent.size, in: cell.frame, topDown: false)
                    let scale = display.width / extent.width
                    let scaled = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                    let positioned = scaled.transformed(by: CGAffineTransform(translationX: display.midX - scaled.extent.midX,
                                                                              y: display.midY - scaled.extent.midY))
                    result = positioned.cropped(to: cell.frame).composited(over: result)
                }
                let note = note.flatMap { note in
                    request.sourceFrame(byTrackID: note.trackId).map {
                        StoryCreationVideoNote.Frame(image: CIImage(cvPixelBuffer: $0).transformed(by: note.transform), placement: note.placement)
                    }
                }
                return self.render(result, request.compositionTime.seconds + offset, note)
            }
        }
    }

    static func videoFrameProcessor(size: CGSize, adjustments: StoryCreationDrafts.Adjustments, canvas: (any StoryCanvasEdits)?) -> VideoFrameProcessor? {
        let framing = adjustments.framing
        let crop = cropRect(in: size, zoom: adjustments.zoom, offset: adjustments.offset, fitsLandscape: framing?.fitsLandscape == true)
        guard crop.width > 0 else { return nil }
        let renderSize = videoSize(cappedWidth: min(crop.width, 1080))
        let scale = renderSize.width / crop.width
        let overlay = adjustments.link?.exportOverlay(size: renderSize)
        let transform = adjustments.colors?.transform(allowGrain: false)
        let backdrop = framing.flatMap { $0.hasBackdrop ? $0.gradient(in: CGRect(origin: .zero, size: renderSize)) : nil }
        let canvasOverlay = canvas?.videoOverlay(size: renderSize)
        let enhance = adjustments.enhance
        let effects: (CIImage) -> CIImage = { source in
            let image = enhanced(source, amount: enhance)
            return transform?(image) ?? image
        }
        return VideoFrameProcessor(size: renderSize, background: { source in
            let sourceCrop = crop.offsetBy(dx: source.extent.minX, dy: source.extent.minY)
            return framed(effects(source), crop: sourceCrop, scale: scale, angle: framing?.angle ?? 0, backdrop: backdrop)
        }, effects: effects, finish: { media, time in
            let linked = overlay?.composited(over: media) ?? media
            if let canvasFrame = canvasOverlay?(time) {
                return photoFrame(canvasFrame).composited(over: linked)
            }
            return linked
        })
    }

    struct DualVideoFrameProcessor {
        let video: StoryDualCameraVideo
        let portrait: CGSize
        let processor: VideoFrameProcessor
        var size: CGSize { processor.size }

        func render(main: CIImage, inset: CIImage?, at time: Double, sourceTime: Double,
                    insetTime: Double, placement: StoryCreationVideoNote.Placement) -> CIImage {
            let main = video.mainZoom.frame(main, at: time)
            let inset = inset.map { video.insetZoom.frame($0, at: insetTime) }
            let frame = video.composite(main: main, inset: inset, at: time, placement: placement, size: size, backgroundFrame: { image in
                processor.background(StoryDualCameraVideo.fill(image, in: CGRect(origin: .zero, size: portrait)))
            }, foregroundFrame: processor.effects)
            return processor.finish(frame, sourceTime)
        }
    }

    static func dualPortraitSize(for sourceSize: CGSize) -> CGSize {
        let crop = cropRect(in: sourceSize, zoom: 1, offset: .zero)
        return videoSize(cappedWidth: min(crop.width, 1080))
    }

    private static func videoSize(cappedWidth: CGFloat) -> CGSize {
        let width = max(18, floor(cappedWidth / 18) * 18)
        return CGSize(width: width, height: width / aspectRatio)
    }

    static func dualVideoFrameProcessor(video: StoryDualCameraVideo, sourceSize: CGSize, adjustments: StoryCreationDrafts.Adjustments,
                                         canvas: (any StoryCanvasEdits)?) -> DualVideoFrameProcessor? {
        let portrait = dualPortraitSize(for: sourceSize)
        guard let processor = videoFrameProcessor(size: portrait, adjustments: adjustments, canvas: canvas) else { return nil }
        return DualVideoFrameProcessor(video: video, portrait: portrait, processor: processor)
    }

    static func dualVideoPreview(main: CGImage, note: StoryCreationVideoNote, at time: Double, baseStart: Double,
                                 adjustments: StoryCreationDrafts.Adjustments, canvas: (any StoryCanvasEdits)?) -> ((StoryCreationVideoNote.Placement) -> CGImage?)? {
        guard let video = note.timing.dualVideo,
              let processor = dualVideoFrameProcessor(video: video, sourceSize: CGSize(width: main.width, height: main.height),
                adjustments: adjustments, canvas: canvas) else { return nil }
        let base = photoFrame(main)
        let inset = video.showsInset ? note.frame(at: time)?.image : nil
        let insetTime = time - note.timing.start + note.timing.trimStart
        return { placement in
            let frame = processor.render(main: base, inset: inset, at: time - baseStart, sourceTime: time,
                                         insetTime: insetTime, placement: placement)
            return imageContext.createCGImage(frame, from: CGRect(origin: .zero, size: processor.size))
        }
    }

    static func assembleVideo(asset: AVAsset, range: ClosedRange<Double>, adjustments: StoryCreationDrafts.Adjustments,
                              canvas: (any StoryCanvasEdits)?, note: StoryCreationVideoNote?, collage: StoryVideoCollage?,
                              soundtrack: StoryCreationAudioTrack?, photoFrames: ((Double) -> CGImage?)? = nil) -> StoryVideoComposition? {
        if let collage {
            return collage.compose(range: range, adjustments: adjustments, canvas: canvas, note: note, soundtrack: soundtrack)
        }
        if let note {
            return note.compose(base: asset, range: range, adjustments: adjustments, canvas: canvas, soundtrack: soundtrack)
        }
        guard let soundtrack else { return nil }
        return composeWithSoundtrack(base: asset, range: range, adjustments: adjustments, canvas: canvas, soundtrack: soundtrack, photoFrames: photoFrames)
    }

    private static func composeWithSoundtrack(base: AVAsset, range: ClosedRange<Double>, adjustments: StoryCreationDrafts.Adjustments,
                                              canvas: (any StoryCanvasEdits)?, soundtrack: StoryCreationAudioTrack,
                                              photoFrames: ((Double) -> CGImage?)?) -> StoryVideoComposition? {
        guard let source = base.tracks(withMediaType: .video).first else { return nil }
        let asset = AVMutableComposition()
        guard let track = asset.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { return nil }
        let requested = CMTimeRange(start: CMTime(seconds: range.lowerBound, preferredTimescale: 600),
                                    end: CMTime(seconds: range.upperBound, preferredTimescale: 600))
        let clip = CMTimeRangeGetIntersection(source.timeRange, otherRange: requested)
        guard clip.duration > .zero, (try? track.insertTimeRange(clip, of: source, at: .zero)) != nil else { return nil }
        track.preferredTransform = source.preferredTransform
        let originalAudio = StoryCreationVideoNote.insertAudio(from: base, range: clip, in: asset, at: .zero)
        let soundtrackLevels = soundtrack.insert(in: asset, storyRange: clip.start.seconds...clip.end.seconds)
        let composition: AVVideoComposition?
        if let photoFrames {
            let size = source.naturalSize
            let mutable = AVMutableVideoComposition(asset: asset, applyingCIFiltersWithHandler: { request in
                if let frame = photoFrames(request.compositionTime.seconds) {
                    request.finish(with: photoFrame(frame, size: size), context: nil)
                } else {
                    request.finish(with: request.sourceImage, context: nil)
                }
            })
            mutable.renderSize = size
            mutable.frameDuration = CMTime(value: 1, timescale: 30)
            composition = mutable
        } else {
            composition = videoComposition(asset: asset, adjustments: adjustments, canvas: canvas, timeOffset: clip.start.seconds)
        }
        guard let composition else { return nil }
        return StoryVideoComposition(asset: asset, video: composition, originalAudio: originalAudio, soundtrackLevels: soundtrackLevels)
    }

    static func video(_ file: StoryDraftFile, adjustments: StoryCreationDrafts.Adjustments = .init(),
                      note: StoryCreationVideoNote? = nil, canvas: (any StoryCanvasEdits)? = nil, collage: StoryVideoCollage? = nil,
                      soundtrack: StoryCreationAudioTrack? = nil, photoFrames: ((Double) -> CGImage?)? = nil) -> Signal<StoryCreationMedia?, NoError> {
        return Signal { subscriber in
            let source = AVURLAsset(url: file.url)
            let range = videoRange(duration: collage?.duration ?? source.duration.seconds, start: adjustments.trimStart, end: adjustments.trimEnd)
            let duration = range.upperBound - range.lowerBound
            let assembled = assembleVideo(asset: source, range: range, adjustments: adjustments, canvas: canvas, note: note,
                                          collage: collage, soundtrack: soundtrack, photoFrames: photoFrames)
            let asset: AVAsset = assembled?.asset ?? source
            guard duration > 0, (note == nil && collage == nil && soundtrack == nil) || assembled != nil,
                  let composition = assembled?.video ?? videoComposition(asset: asset, adjustments: adjustments, canvas: canvas) else {
                subscriber.putNext(nil)
                subscriber.putCompletion()
                return EmptyDisposable
            }


            guard let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
                subscriber.putNext(nil)
                subscriber.putCompletion()
                return EmptyDisposable
            }
            export.shouldOptimizeForNetworkUse = true
            export.videoComposition = composition
            if let assembled {
                export.audioMix = assembled.audioMix(muted: adjustments.muted == true)
            } else if adjustments.muted == true {
                let mix = AVMutableAudioMix()
                mix.inputParameters = asset.tracks(withMediaType: .audio).map { track in
                    let parameters = AVMutableAudioMixInputParameters(track: track)
                    parameters.setVolume(0, at: .zero)
                    return parameters
                }
                export.audioMix = mix
            }
            if assembled == nil {
                export.timeRange = CMTimeRange(start: CMTime(seconds: range.lowerBound, preferredTimescale: 600),
                                               duration: CMTime(seconds: duration, preferredTimescale: 600))
            }
            return runExport(export, fileType: .mp4, retaining: (file, note, collage, soundtrack), subscriber: subscriber) { result in
                let outputAsset = AVURLAsset(url: result.url)
                let selectedCover = adjustments.coverTime.map { max(0, min($0 - range.lowerBound, duration - 0.1)) }
                guard let preview = videoPreview(outputAsset, at: selectedCover ?? 0) ?? videoPreview(outputAsset) else { return nil }
                return StoryCreationMedia(preview: preview, dimensions: PixelDimensions(composition.renderSize),
                    content: .video(result, duration: duration, coverTime: selectedCover),
                    mediaAreas: (adjustments.link.map { [$0.area] } ?? []) + (canvas?.mediaAreas ?? []), caption: adjustments.caption)
            }
        } |> runOn(queue)
    }

    static func reframedCrop(in size: CGSize, zoom: CGFloat, offset: CGPoint, translation: CGPoint, scale: CGFloat,
                             anchor: CGPoint, fitsLandscape: Bool = false) -> (zoom: CGFloat, offset: CGPoint) {
        let oldCrop = cropRect(in: size, zoom: zoom, offset: offset, fitsLandscape: fitsLandscape)
        let newZoom = min(4, max(1, zoom * scale))
        let newSize = CGSize(width: oldCrop.width * zoom / newZoom, height: oldCrop.height * zoom / newZoom)
        let x = oldCrop.minX + anchor.x * (oldCrop.width - newSize.width) - translation.x * newSize.width
        let y = oldCrop.minY + anchor.y * (oldCrop.height - newSize.height) - translation.y * newSize.height
        let origin = CGPoint(x: cropOrigin(x, available: size.width - newSize.width),
                             y: cropOrigin(y, available: size.height - newSize.height))
        return (newZoom, CGPoint(x: (origin.x - (size.width - newSize.width) / 2) / newSize.width,
                                 y: (origin.y - (size.height - newSize.height) / 2) / newSize.height))
    }

    static func cropRect(in size: CGSize, zoom: CGFloat, offset: CGPoint, fitsLandscape: Bool = false) -> CGRect {
        let width = (fitsLandscape ? size.width : min(size.width, size.height * aspectRatio)) / zoom
        let height = width / aspectRatio
        let x = (size.width - width) / 2 + offset.x * width
        let y = (size.height - height) / 2 + offset.y * height
        return CGRect(x: cropOrigin(x, available: size.width - width), y: cropOrigin(y, available: size.height - height),
                      width: width, height: height)
    }

    static func sourceToStoryTransform(size: CGSize, zoom: CGFloat, offset: CGPoint, framing: StoryCreationFraming?) -> CGAffineTransform {
        let crop = cropRect(in: size, zoom: zoom, offset: offset, fitsLandscape: framing?.fitsLandscape == true)
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        return CGAffineTransform(scaleX: 1 / crop.width, y: 1 / crop.height)
            .translatedBy(x: -crop.minX, y: crop.maxY - size.height)
            .translatedBy(x: center.x, y: center.y)
            .rotated(by: -(framing?.angle ?? 0))
            .translatedBy(x: -center.x, y: -center.y)
    }

    private static func cropOrigin(_ origin: CGFloat, available: CGFloat) -> CGFloat {
        min(max(min(0, available), origin), max(0, available))
    }

    private static func framed(_ image: CIImage, crop: CGRect, scale: CGFloat, angle: CGFloat, backdrop: CIImage?) -> CIImage {
        let center = CGPoint(x: image.extent.midX, y: image.extent.midY)
        let rotation = CGAffineTransform(translationX: center.x, y: center.y)
            .rotated(by: angle).translatedBy(x: -center.x, y: -center.y)
        let output = (angle == 0 ? image : image.transformed(by: rotation)).cropped(to: crop)
            .transformed(by: CGAffineTransform(translationX: -crop.minX, y: -crop.minY))
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        return backdrop.map { output.composited(over: $0) } ?? output
    }

    private static func enhanced(_ image: CIImage, amount: CGFloat) -> CIImage {
        guard amount != 0 else { return image }
        return image.applyingFilter("CIColorControls", parameters: [
            kCIInputSaturationKey: 1 + amount * 0.4,
            kCIInputContrastKey: 1 + amount * 0.3,
        ])
    }
}

private extension StoryCreationLink {
    func exportOverlay(size: CGSize) -> CIImage? { overlay(size: size)?.cgImage.map { .init(cgImage: $0) } }
}
