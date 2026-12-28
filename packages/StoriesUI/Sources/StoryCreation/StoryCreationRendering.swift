import LoomCore
import LoomUI
import PlatformServices
import Colors; import ImageDecodeXPC
import Foundation
import SwiftSignalKit
import TelegramCore

let storyPictures = Platform.current.pictures
private let storyMaskColors = (PlatformColor(red: 0, green: 0, blue: 0), PlatformColor(red: 1, green: 1, blue: 1))

private extension AffineTransform {
    init(matching transform: CGAffineTransform) {
        self.init(m11: transform.a, m12: transform.b, m21: transform.c, m22: transform.d, tX: transform.tx, tY: transform.ty)
    }
}

func storyPicture(_ image: PlatformImage) -> PlatformPicture { storyPictures.picture(image) }

func storyPicture(_ image: PlatformImage, stretchedTo size: CGSize) -> PlatformPicture {
    storyPicture(image).transformed(by: AffineTransform(scaleByX: size.width / CGFloat(image.width), byY: size.height / CGFloat(image.height)))
}

extension PlatformMediaEditing {
    func picture(of source: PlatformMediaSource) -> (size: CGSize, start: Double)? {
        switch source {
        case let .url(url): return inspect(url: url).flatMap { $0.hasVideo ? (size: $0.orientedSize, start: $0.videoStart) : nil }
        case let .composition(composition): return (size: composition.renderSize, start: 0)
        }
    }
}

package struct StoryCreationColorSettings: Codable {
    package enum Tool: String {
        case enhance, brightness, contrast, saturation, warmth, fade, highlights, shadows, grain, vignette
    }

    package enum Channel: String, CaseIterable {
        case all, red, green, blue
    }

    package enum TintBand: Int, CaseIterable {
        case shadows, highlights
    }

    package struct Tint: Codable {
        package var color: UInt32?
        package var intensity: Double = 0.5

        package init(color: UInt32? = nil, intensity: Double = 0.5) { (self.color, self.intensity) = (color, intensity) }

        package var isActive: Bool { color != nil && intensity > 0 }

        package func apply(to channel: Double, shift: Int, band: TintBand) -> Double {
            guard isActive, let color else { return channel }
            let component = Double((color >> shift) & 255) / 255
            let value = band == .shadows ? channel : 1 - channel
            let weight = band == .shadows ? component : 1 - component
            let raised = ((-0.003671 * value + 0.3842) * value + 0.3764) * value + 0.2515
            let tinted = min(1, max(0, value + (raised - value) * weight * min(1, intensity) * 2))
            return band == .shadows ? tinted : 1 - tinted
        }
    }

    package struct Blur: Codable {
        package enum Mode: Int, Codable, CaseIterable {
            case off, radial, linear
        }

        package var mode: Mode = .off
        package var intensity: CGFloat = 0.5
        package var position = CGPoint(x: 0.5, y: 0.5)
        package var size: CGFloat = 0.24
        package var falloff: CGFloat = 0.12
        package var rotation: CGFloat = 0

        package init(mode: Mode = .off, intensity: CGFloat = 0.5, position: CGPoint = CGPoint(x: 0.5, y: 0.5), size: CGFloat = 0.24, falloff: CGFloat = 0.12, rotation: CGFloat = 0) {
            (self.mode, self.intensity, self.position) = (mode, intensity, position)
            (self.size, self.falloff, self.rotation) = (size, falloff, rotation)
        }

        package var isActive: Bool { mode != .off && intensity > 0 }

        package func apply(to image: PlatformPicture) -> PlatformPicture {
            let bounds = image.extent
            guard isActive, bounds.width > 0, bounds.height > 0 else { return image }
            let y = bounds.minY + bounds.height * position.y
            let center = CGPoint(x: bounds.minX + bounds.width * position.x, y: bounds.maxY - (y - bounds.minY))
            let radius = max(0.01, size) * bounds.width
            let inner = radius * min(0.98, max(0, falloff))
            let mask: PlatformPicture
            if mode == .radial {
                mask = storyPictures.radialGradient(storyMaskColors, center: center, radii: (inner, radius))
            } else {
                let normal = CGPoint(x: -sin(rotation), y: -cos(rotation))
                let sides = [CGFloat(-1), 1].map { (sign: CGFloat) -> PlatformPicture in
                    let start: CGFloat = inner * sign, end: CGFloat = radius * sign
                    return storyPictures.linearGradient(storyMaskColors, from: CGPoint(x: center.x + normal.x * start, y: center.y + normal.y * start),
                                                        to: CGPoint(x: center.x + normal.x * end, y: center.y + normal.y * end))
                }
                mask = sides[0].applying(.maximum(sides[1]))
            }
            let feathered = mask.cropped(to: bounds).applying(.polynomial(0, 0, 3, -2))
            let sigma = (4 + min(1, intensity) * 26).rounded() * bounds.width / 1080
            return image.applying(.blur(sigma: sigma)).applying(.masked(feathered, over: image)).cropped(to: bounds)
        }
    }

    package static let identity: [Double] = [0, 0.25, 0.5, 0.75, 1]
    package var values: [String: Double] = [:]
    package var curves: [String: [Double]] = [:]
    var shadowsTint: Tint?
    var highlightsTint: Tint?
    package var blur: Blur?

    package init() {}

    package func tint(_ band: TintBand) -> Tint {
        (band == .shadows ? shadowsTint : highlightsTint) ?? .init()
    }

    package mutating func setTint(_ tint: Tint, for band: TintBand) {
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

    package func value(_ tool: Tool) -> Double { values[tool.rawValue] ?? 0 }

    package func transform(grainStrength: Double = 1) -> (PlatformPicture) -> PlatformPicture {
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
        let vignette = min(1, max(-1, value(.vignette)))
        let grain = min(1, max(0, value(.grain))) * grainStrength
        return { image in
            var image = image
            let brightness = value(.brightness)
            let contrast = value(.contrast)
            let saturation = value(.saturation)
            if brightness != 0 || contrast != 0 || saturation != 0 {
                image = image.applying(.colorControls(brightness: brightness * 0.4, contrast: 1 + contrast * 0.7, saturation: 1 + saturation))
            }
            if value(.warmth) != 0 {
                image = image.applying(.temperature(neutral: 6500, target: 6500 - value(.warmth) * 2300))
            }
            if value(.shadows) != 0 || value(.highlights) != 0 {
                image = image.applying(.highlightShadow(highlights: 1 + value(.highlights), shadows: value(.shadows)))
            }
            if fade > 0 {
                image = image.applying(.encodeSRGB).applying(.polynomial(0.2878 * fade, 1 - 1.1603 * fade, 1.708 * fade, -0.9772 * fade)).applying(.decodeSRGB)
            }
            if let tintCube {
                image = image.applying(.encodeSRGB).applying(.colorCube(tintCube, dimension: dimension)).applying(.decodeSRGB)
            }
            if let master, master.count == 5, master != Self.identity {
                image = image.applying(.toneCurve(master))
            }
            if let cube {
                image = image.applying(.colorCube(cube, dimension: dimension))
            }
            if vignette != 0 || grain > 0 {
                image = image.applying(.encodeSRGB).applying(.vignetteAndGrain(vignette: vignette, grain: grain)).applying(.decodeSRGB)
            }
            return blur?.apply(to: image) ?? image
        }
    }
}

package struct StoryCreationFraming: Codable {
    package var angle: CGFloat
    private let landscapeFit: Bool?
    private let top: UInt32
    private let bottom: UInt32

    package var fitsLandscape: Bool { landscapeFit == true }
    var hasBackdrop: Bool { fitsLandscape || angle != 0 }

    package static func forImport(_ poster: PlatformImage) -> Self? {
        guard poster.width >= poster.height else { return nil }
        return Self(angle: 0, source: poster, landscapeFit: true)
    }

    package static func forVideoImport(_ url: URL) -> Self? {
        guard let info = Platform.current.mediaEditing?.inspect(url: url), info.hasVideo else { return nil }
        let size = info.orientedSize
        guard size.width >= size.height, let poster = StoryCreationRendering.videoPreview(.url(url)) else { return nil }
        return forImport(poster)
    }

    package init(angle: CGFloat, source: PlatformImage, landscapeFit: Bool? = nil) {
        self.angle = angle
        self.landscapeFit = landscapeFit
        let bytes = source.pixels(width: 5, height: 5, colorSpace: .sRGB).map { [UInt8]($0.premultipliedRGBA) }
        func rgb(row: Int) -> UInt32 {
            let start = (row * 5 + 2) * 4
            return (bytes?[start ..< start + 3] ?? []).reduce(UInt32(0)) { sum, byte in sum << 8 | UInt32(byte) }
        }
        (top, bottom) = (rgb(row: 0), rgb(row: 4))
    }

    private static func color(_ rgb: UInt32) -> PlatformColor {
        PlatformColor(red: CGFloat((rgb >> 16) & 255) / 255, green: CGFloat((rgb >> 8) & 255) / 255, blue: CGFloat(rgb & 255) / 255)
    }

    func gradient(in bounds: CGRect) -> PlatformPicture {
        storyPictures.linearGradient((Self.color(bottom), Self.color(top)), from: CGPoint(x: 0, y: bounds.minY), to: CGPoint(x: 0, y: bounds.maxY)).cropped(to: bounds)
    }
}

package enum StoryDualCameraCorner: Int {
    case topRight, topLeft, bottomRight, bottomLeft

    package func placement(in size: CGSize) -> StoryCreationVideoNote.Placement {
        guard size.width > 0, size.height > 0 else { return .init() }
        let left = self == .topLeft || self == .bottomLeft
        let bottom = self == .bottomLeft || self == .bottomRight
        let x = 267.0 / 1080.0
        let y = size.width / size.height * 438.0 / 1080.0
        return StoryCreationVideoNote.Placement(center: CGPoint(x: left ? x : 1 - x, y: bottom ? 1 - y : y), widthFraction: 160.0 / 393.0)
    }
}

package enum StoryDualCameraMotion {
    package static let duration = 0.5
    package static let spring: [CGFloat] = [0, 0.1123, 0.316, 0.5104, 0.665, 0.7777, 0.8558, 0.908, 0.942,
                                   0.9639, 0.9777, 0.9863, 0.9917, 0.9949, 0.9969, 0.9982, 1]

    package static func progress(_ time: Double) -> CGFloat {
        let index = max(0, min(1, time / duration)) * Double(spring.count - 1)
        let lower = Int(index)
        let upper = min(spring.count - 1, lower + 1)
        return spring[lower] + (spring[upper] - spring[lower]) * CGFloat(index - Double(lower))
    }
}

package struct StoryDualCameraVideo: Codable, Equatable {
    package let mainZoom: StoryCaptureZoom
    package let insetZoom: StoryCaptureZoom
    package var swaps: [Double] = []
    package var showsInset = true

    package init(mainZoom: StoryCaptureZoom, insetZoom: StoryCaptureZoom, swaps: [Double] = [], showsInset: Bool = true) {
        (self.mainZoom, self.insetZoom, self.swaps, self.showsInset) = (mainZoom, insetZoom, swaps, showsInset)
    }

    package func transition(at time: Double) -> (swapped: Bool, elapsed: Double) {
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

    func composite(main: PlatformPicture, inset: PlatformPicture?, at time: Double, placement: StoryCreationVideoNote.Placement, size: CGSize,
                   backgroundFrame: (PlatformPicture) -> PlatformPicture, foregroundFrame: (PlatformPicture) -> PlatformPicture) -> PlatformPicture {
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

    package static func fill(_ image: PlatformPicture, in rect: CGRect, rotation: CGFloat = 0) -> PlatformPicture {
        let scale = max(rect.width / image.extent.width, rect.height / image.extent.height)
        let transform = CGAffineTransform(translationX: rect.midX, y: rect.midY)
            .rotated(by: rotation.isFinite ? -rotation : 0)
            .scaledBy(x: scale, y: scale)
            .translatedBy(x: -image.extent.midX, y: -image.extent.midY)
        return image.transformed(by: AffineTransform(matching: transform)).cropped(to: rect)
    }

    private static func overlay(_ source: PlatformPicture, on base: PlatformPicture, in rect: CGRect, radius: CGFloat, alpha: CGFloat, rotation: CGFloat = 0) -> PlatformPicture {
        let mask = storyPictures.roundedRect(rect, radius: radius, color: PlatformColor(red: 1, green: 1, blue: 1, alpha: alpha))
        return fill(source, in: rect, rotation: rotation).applying(.masked(mask, over: base, byAlpha: true)).cropped(to: base.extent)
    }
}

package struct StoryRecordedSegment {
    package let file: StoryDraftFile
    package let zoom: StoryCaptureZoom
}

package struct StoryCaptureZoom: Codable, Equatable {
    private struct Sample: Codable, Equatable {
        let time: Double
        let factor: CGFloat
    }

    private var samples: [Sample]

    package init(factor: CGFloat = 1, at time: Double = 0) {
        samples = [Sample(time: time.isFinite ? time : 0, factor: Self.clamped(factor))]
    }

    package var needsRendering: Bool { samples.contains { $0.factor > 1 } }

    private static func clamped(_ factor: CGFloat) -> CGFloat {
        factor.isFinite ? min(4, max(1, factor)) : 1
    }

    package mutating func record(_ factor: CGFloat, at time: Double) {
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

    package func frame(_ image: PlatformPicture, at time: Double) -> PlatformPicture {
        let factor = factor(at: time)
        guard factor > 1 else { return image }
        let bounds = image.extent
        let transform = CGAffineTransform(a: factor, b: 0, c: 0, d: factor,
                                          tx: bounds.midX * (1 - factor), ty: bounds.midY * (1 - factor))
        return image.transformed(by: AffineTransform(matching: transform)).cropped(to: bounds)
    }
}

package enum StoryCreationRendering {
    static let aspectRatio: CGFloat = 9.0 / 16.0
    package static let maximumVideoDuration: Double = 60
    private static let queue = Queue(name: "StoryCreationRendering")
    private static let renderer = storyPictures.renderer(managesColor: true)

    package static func readPhoto(_ url: URL, maximumPixelSize: Int = 4096, client: ImageDecodeClient = .shared) -> PlatformImage? {
        photoResult(url, maximumPixelSize: maximumPixelSize, client: client)?.image.flatMap { Platform.current.image($0) }
    }

    package static func photoResult(_ url: URL, maximumPixelSize: Int = 4096, client: ImageDecodeClient = .shared) -> ImageDecodeResult? {
        guard let data = isolatedImageData(contentsOf: url) else { return nil }
        var options = ImageDecodeOptions(maxPixelSize: maximumPixelSize)
        options.preserveSourceColorSpace = true
        return client.decodeSynchronously(data, options: options)
    }

    package static func photo(_ image: PlatformImage, adjustments: StoryCreationDrafts.Adjustments, note: StoryCreationVideoNote.Frame? = nil, grainStrength: Double = 1) -> PlatformImage? {
        let input = storyPicture(image)
        let crop = cropRect(in: input.extent.size, zoom: adjustments.zoom, offset: adjustments.offset, fitsLandscape: adjustments.framing?.fitsLandscape == true)
        let scale = min(1, 1080 / crop.width)
        let bounds = CGRect(origin: .zero, size: CGSize(width: crop.width * scale, height: crop.height * scale)).integral
        let adjusted = enhanced(input, amount: adjustments.enhance)
        let backdrop = adjustments.framing.flatMap { $0.hasBackdrop ? $0.gradient(in: bounds) : nil }
        var output = framed(adjustments.colors?.transform(grainStrength: grainStrength)(adjusted) ?? adjusted, crop: crop, scale: scale, angle: adjustments.framing?.angle ?? 0, backdrop: backdrop)
        if let note {
            output = note.composited(over: output)
        }
        output = adjustments.link?.exportOverlay(size: bounds.size)?.composited(over: output) ?? output
        return renderer.image(output, in: bounds)
    }

    package static func smallCopy(of image: PlatformImage, width: CGFloat, fitsLandscape: Bool) -> PlatformImage? {
        let input = storyPicture(image), scale = width / cropRect(in: input.extent.size, zoom: 1, offset: .zero, fitsLandscape: fitsLandscape).width
        guard scale < 0.8 else { return nil }
        let size = CGSize(width: (input.extent.width * scale).rounded(), height: (input.extent.height * scale).rounded())
        return renderer.image(input.resized(to: size), in: CGRect(origin: .zero, size: size))
    }

    package static func notePlacementPreview(_ image: PlatformImage, adjustments: StoryCreationDrafts.Adjustments,
                                     canvas: (any StoryCanvasEdits)?, time: Double) -> ((StoryCreationVideoNote.Frame) -> PlatformImage?)? {
        var framing = adjustments
        framing.link = nil
        guard let framed = photo(image, adjustments: framing) else { return nil }
        let base = storyPicture(framed)
        let linkLayer = adjustments.link?.exportOverlay(size: base.extent.size)
        let canvasLayer = canvas?.videoOverlay(size: base.extent.size)?(time).flatMap { Platform.current.image($0) }.map(storyPicture)
        let overlay = canvasLayer.map { layer in linkLayer.map { layer.composited(over: $0) } ?? layer } ?? linkLayer
        return { note in
            let media = note.composited(over: base)
            return renderer.image(overlay?.composited(over: media) ?? media, in: base.extent)
        }
    }

    package static func blurredPreview(_ image: PlatformImage) -> PlatformImage? {
        let source = storyPicture(image)
        let scale = 48 / max(source.extent.width, source.extent.height)
        let small = source.transformed(by: AffineTransform(scale: scale))
        return renderer.image(small.applying(.blur(sigma: 4)), in: small.extent)
    }

    package static func videoPreview(_ source: PlatformMediaSource, at time: Double = 0) -> PlatformImage? {
        Platform.current.mediaEditing?.frame(of: source, at: time, maximumSize: CGSize(width: 1080, height: 1920), tolerance: 1.0 / 30.0)
    }

    package static func dualCameraNote(main: URL, inset: StoryDraftFile, offset: Double, corner: StoryDualCameraCorner, video: StoryDualCameraVideo) -> StoryCreationVideoNote? {
        guard offset.isFinite, let media = Platform.current.mediaEditing,
              let baseInfo = media.inspect(url: main), baseInfo.hasVideo,
              let insetInfo = media.inspect(url: inset.url), insetInfo.hasVideo else { return nil }
        let duration = insetInfo.videoDuration
        let start = baseInfo.videoStart + max(0, offset)
        let timing = StoryCreationVideoNote.Timing(start: start, duration: duration, trimStart: max(0, -offset), trimEnd: duration,
            placement: corner.placement(in: CGSize(width: 9, height: 16)), dualVideo: video)
        return timing.isValid && timing.start < baseInfo.videoEnd ? StoryCreationVideoNote(file: inset, timing: timing) : nil
    }

    package static func renderCaptureZoom(_ file: StoryDraftFile, zoom: StoryCaptureZoom) -> Signal<StoryDraftFile?, NoError> {
        return Signal { subscriber in
            guard zoom.needsRendering else {
                subscriber.putNext(file)
                subscriber.putCompletion()
                return EmptyDisposable
            }
            guard let media = Platform.current.mediaEditing,
                  let info = media.inspect(url: file.url), info.hasVideo else {
                subscriber.putNext(nil)
                subscriber.putCompletion()
                return EmptyDisposable
            }
            let videoStart = info.videoStart
            let composition = media.makePictureComposition(of: .url(file.url), renderSize: nil, frameDuration: nil, renderer: nil) {
                zoom.frame($0, at: $1 - videoStart)
            }
            return runExport(.composition(composition), fileType: .mov, timeRange: nil, optimizeForNetwork: false, retaining: file, subscriber: subscriber) { $0 }
        } |> runOn(queue)
    }

    package static func joinCameraSegments(_ segments: [StoryRecordedSegment]) -> Signal<StoryDraftFile?, NoError> {
        return Signal { subscriber in
            guard let composition = cameraSegmentComposition(segments) else {
                subscriber.putNext(nil)
                subscriber.putCompletion()
                return EmptyDisposable
            }
            return runExport(.composition(composition), fileType: .mov, timeRange: nil, optimizeForNetwork: false, retaining: segments, subscriber: subscriber) { $0 }
        } |> runOn(queue)
    }

    private static func runExport<Output>(_ source: PlatformMediaSource, fileType: PlatformMediaExportFileType,
                                          timeRange: PlatformMediaRange?, optimizeForNetwork: Bool, retaining sources: Any,
                                          subscriber: Subscriber<Output?, NoError>, output: @escaping (StoryDraftFile) -> Output?) -> Disposable {
        guard let media = Platform.current.mediaEditing else {
            subscriber.putNext(nil)
            subscriber.putCompletion()
            return EmptyDisposable
        }
        let suffix = fileType == .mov ? "mov" : "mp4"
        let file = StoryDraftFile.temporary(suffix)
        let observation = media.export(source, to: file.url, fileType: fileType, timeRange: timeRange, optimizeForNetwork: optimizeForNetwork) { ok in
            subscriber.putNext(ok ? output(file) : nil)
            subscriber.putCompletion()
            _ = sources
        }
        return ActionDisposable { observation.cancel() }
    }

    private static func cameraSegmentComposition(_ segments: [StoryRecordedSegment]) -> PlatformVideoComposition? {
        struct Part {
            let start: Double
            let end: Double
            let transform: AffineTransform
            let zoom: StoryCaptureZoom
        }
        guard let media = Platform.current.mediaEditing else { return nil }
        let builder = media.makeCompositionBuilder()
        var videoTrackID: Int32?
        var audioTrackID: Int32?
        var size: CGSize?
        var cursor: Double = 0
        var parts: [Part] = []
        for segment in segments {
            guard let info = media.inspect(url: segment.file.url), info.hasVideo else { return nil }
            let duration = min(info.videoDuration, maximumVideoDuration - cursor)
            guard duration > 0 else { break }
            let range = PlatformMediaRange(start: info.videoStart, duration: duration)
            guard let inserted = builder.insertVideo(from: segment.file.url, range: range, at: cursor, intoTrack: videoTrackID) else { return nil }
            videoTrackID = inserted.trackID
            if let insertedAudio = builder.insertAudio(from: segment.file.url, range: range, at: cursor, intoTrack: audioTrackID) {
                audioTrackID = insertedAudio
            }
            let end = cursor + inserted.timeRange.duration
            parts.append(Part(start: cursor, end: end, transform: inserted.preferredTransform, zoom: segment.zoom))
            if size == nil {
                let crop = cropRect(in: info.orientedSize, zoom: 1, offset: .zero)
                size = videoSize(cappedWidth: min(1080, crop.width))
            }
            cursor = end
        }
        guard let size, let last = parts.last else { return nil }
        let timeline = parts
        builder.applyPictureFilter(renderSize: size, frameDuration: nil, renderer: nil) { source, time in
            let part = timeline.first { time < $0.end } ?? last
            let zoomed = part.zoom.frame(source.transformed(by: part.transform), at: time - part.start)
            let bounds = zoomed.extent
            let crop = cropRect(in: bounds.size, zoom: 1, offset: .zero).offsetBy(dx: bounds.minX, dy: bounds.minY)
            return framed(zoomed, crop: crop, scale: size.width / crop.width, angle: 0, backdrop: nil)
        }
        return builder.build()
    }

    package static func videoRange(duration: Double, start: Double?, end: Double?) -> ClosedRange<Double> {
        let available = max(0, duration.isFinite ? duration : 0)
        let lower = min(max(0, start ?? 0), max(0, available - 0.01))
        let upper = max(min(available, lower + 0.01), min(available, lower + maximumVideoDuration, end ?? available))
        return lower ... upper
    }

    package static func videoComposition(source: PlatformMediaSource, adjustments: StoryCreationDrafts.Adjustments, canvas: (any StoryCanvasEdits)? = nil, timeOffset: Double = 0) -> PlatformVideoComposition? {
        guard let media = Platform.current.mediaEditing else { return nil }
        guard let size = media.picture(of: source)?.size else { return nil }
        guard let processor = videoFrameProcessor(size: size, adjustments: adjustments, canvas: canvas) else { return nil }
        return media.makePictureComposition(of: source, renderSize: processor.size, frameDuration: nil, renderer: nil) {
            processor.render($0, $1 + timeOffset, nil)
        }
    }

    struct VideoFrameProcessor {
        let size: CGSize
        let background: (PlatformPicture) -> PlatformPicture
        let effects: (PlatformPicture) -> PlatformPicture
        let finish: (PlatformPicture, Double) -> PlatformPicture

        func render(_ source: PlatformPicture, _ time: Double, _ note: StoryCreationVideoNote.Frame?) -> PlatformPicture {
            let frame = background(source)
            return finish(note?.composited(over: frame) ?? frame, time)
        }
    }

    static func videoFrameProcessor(size: CGSize, adjustments: StoryCreationDrafts.Adjustments, canvas: (any StoryCanvasEdits)?) -> VideoFrameProcessor? {
        let framing = adjustments.framing
        let crop = cropRect(in: size, zoom: adjustments.zoom, offset: adjustments.offset, fitsLandscape: framing?.fitsLandscape == true)
        guard crop.width > 0 else { return nil }
        let renderSize = videoSize(cappedWidth: min(crop.width, 1080))
        let scale = renderSize.width / crop.width
        let overlay = adjustments.link?.exportOverlay(size: renderSize)
        let transform = adjustments.colors?.transform(grainStrength: 0)
        let backdrop = framing.flatMap { $0.hasBackdrop ? $0.gradient(in: CGRect(origin: .zero, size: renderSize)) : nil }
        let canvasOverlay = canvas?.videoOverlay(size: renderSize)
        let enhance = adjustments.enhance
        let effects: (PlatformPicture) -> PlatformPicture = { source in
            let image = enhanced(source, amount: enhance)
            return transform?(image) ?? image
        }
        return VideoFrameProcessor(size: renderSize, background: { source in
            let sourceCrop = crop.offsetBy(dx: source.extent.minX, dy: source.extent.minY)
            return framed(effects(source), crop: sourceCrop, scale: scale, angle: framing?.angle ?? 0, backdrop: backdrop)
        }, effects: effects, finish: { media, time in
            let linked = overlay?.composited(over: media) ?? media
            if let canvasFrame = canvasOverlay?(time).flatMap({ Platform.current.image($0) }) {
                return storyPicture(canvasFrame).composited(over: linked)
            }
            return linked
        })
    }

    struct DualVideoFrameProcessor {
        let video: StoryDualCameraVideo
        let portrait: CGSize
        let processor: VideoFrameProcessor
        var size: CGSize { processor.size }

        func render(main: PlatformPicture, inset: PlatformPicture?, at time: Double, sourceTime: Double,
                    insetTime: Double, placement: StoryCreationVideoNote.Placement) -> PlatformPicture {
            let main = video.mainZoom.frame(main, at: time)
            let inset = inset.map { video.insetZoom.frame($0, at: insetTime) }
            let frame = video.composite(main: main, inset: inset, at: time, placement: placement, size: size, backgroundFrame: { image in
                processor.background(StoryDualCameraVideo.fill(image, in: CGRect(origin: .zero, size: portrait)))
            }, foregroundFrame: processor.effects)
            return processor.finish(frame, sourceTime)
        }
    }

    package static func dualPortraitSize(for sourceSize: CGSize) -> CGSize {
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

    package static func dualVideoPreview(main: PlatformImage, note: StoryCreationVideoNote, at time: Double, baseStart: Double,
                                 adjustments: StoryCreationDrafts.Adjustments, canvas: (any StoryCanvasEdits)?) -> ((StoryCreationVideoNote.Placement) -> PlatformImage?)? {
        guard let video = note.timing.dualVideo,
              let processor = dualVideoFrameProcessor(video: video, sourceSize: CGSize(width: main.width, height: main.height),
                adjustments: adjustments, canvas: canvas) else { return nil }
        let base = storyPicture(main)
        let inset = video.showsInset ? note.frame(at: time)?.image : nil
        let insetTime = time - note.timing.start + note.timing.trimStart
        return { placement in
            let frame = processor.render(main: base, inset: inset, at: time - baseStart, sourceTime: time,
                                         insetTime: insetTime, placement: placement)
            return renderer.image(frame, in: CGRect(origin: .zero, size: processor.size))
        }
    }

    package static func assembleVideo(source: PlatformMediaSource, range: ClosedRange<Double>, adjustments: StoryCreationDrafts.Adjustments,
                              canvas: (any StoryCanvasEdits)?, note: StoryCreationVideoNote?, collage: StoryVideoCollage?,
                              soundtrack: StoryCreationAudioTrack?, photoFrames: ((Double) -> PlatformImage?)? = nil) -> StoryVideoComposition? {
        if let collage {
            return collage.compose(range: range, adjustments: adjustments, canvas: canvas, note: note, soundtrack: soundtrack)
        }
        if let note {
            return note.compose(base: source, range: range, adjustments: adjustments, canvas: canvas, soundtrack: soundtrack)
        }
        guard let soundtrack else { return nil }
        return composeWithSoundtrack(base: source, range: range, adjustments: adjustments, canvas: canvas, soundtrack: soundtrack, photoFrames: photoFrames)
    }

    private static func composeWithSoundtrack(base: PlatformMediaSource, range: ClosedRange<Double>, adjustments: StoryCreationDrafts.Adjustments,
                                              canvas: (any StoryCanvasEdits)?, soundtrack: StoryCreationAudioTrack,
                                              photoFrames: ((Double) -> PlatformImage?)?) -> StoryVideoComposition? {
        guard let media = Platform.current.mediaEditing else { return nil }
        let builder = media.makeCompositionBuilder()
        let requested = PlatformMediaRange(start: range.lowerBound, end: range.upperBound)
        let inserted = builder.insertVideo(from: base, range: requested, at: 0, intoTrack: nil, preserveTransform: true)
        guard let inserted, inserted.timeRange.duration > 0 else { return nil }
        let clip = inserted.timeRange
        let originalAudio = builder.insertAllAudio(from: base, range: clip, at: 0)
        let soundtrackLevels = soundtrack.insert(in: builder, storyRange: clip.start...clip.end)
        if let photoFrames {
            let size = inserted.naturalSize
            builder.applyPictureFilter(renderSize: size, frameDuration: (1, 30), renderer: nil) { source, time in
                photoFrames(time).map { storyPicture($0, stretchedTo: size) } ?? source
            }
        } else {
            guard let orientedSize = media.picture(of: base)?.size,
                  let processor = videoFrameProcessor(size: orientedSize, adjustments: adjustments, canvas: canvas) else { return nil }
            let timeOffset = clip.start
            builder.applyPictureFilter(renderSize: processor.size, frameDuration: nil, renderer: nil) {
                processor.render($0, $1 + timeOffset, nil)
            }
        }
        return StoryVideoComposition(composition: builder.build(), originalAudio: originalAudio, soundtrackLevels: soundtrackLevels)
    }

    static func exportedVideo(_ file: StoryDraftFile, cover: PlatformImage, coverTime: Double?, size: CGSize, duration: Double, areas: [MediaArea]) -> StoryCreationMedia? {
        guard let preview = cover.cgImage else { return nil }
        return StoryCreationMedia(preview: preview, dimensions: PixelDimensions(size), content: .video(file, duration: duration, coverTime: coverTime), mediaAreas: areas)
    }

    package static func video(_ file: StoryDraftFile, adjustments: StoryCreationDrafts.Adjustments = .init(),
                      note: StoryCreationVideoNote? = nil, canvas: (any StoryCanvasEdits)? = nil, collage: StoryVideoCollage? = nil,
                      soundtrack: StoryCreationAudioTrack? = nil, photoFrames: ((Double) -> PlatformImage?)? = nil) -> Signal<StoryCreationMedia?, NoError> {
        return Signal { subscriber in
            guard let media = Platform.current.mediaEditing else {
                subscriber.putNext(nil)
                subscriber.putCompletion()
                return EmptyDisposable
            }
            let source: PlatformMediaSource = .url(file.url)
            let sourceDuration = collage?.duration ?? media.inspect(url: file.url)?.duration ?? 0
            let range = videoRange(duration: sourceDuration, start: adjustments.trimStart, end: adjustments.trimEnd)
            let duration = range.upperBound - range.lowerBound
            let assembled = assembleVideo(source: source, range: range, adjustments: adjustments, canvas: canvas, note: note,
                                          collage: collage, soundtrack: soundtrack, photoFrames: photoFrames)
            guard duration > 0, (note == nil && collage == nil && soundtrack == nil) || assembled != nil else {
                subscriber.putNext(nil)
                subscriber.putCompletion()
                return EmptyDisposable
            }
            let exportComposition: PlatformVideoComposition
            if let assembled {
                exportComposition = assembled.applyingAudioVolumes(muted: adjustments.muted == true)
            } else {
                guard let simple = videoComposition(source: source, adjustments: adjustments, canvas: canvas) else {
                    subscriber.putNext(nil)
                    subscriber.putCompletion()
                    return EmptyDisposable
                }
                exportComposition = adjustments.muted == true ? simple.withAudioVolumes(muted: true, trackVolumes: [:]) : simple
            }
            let renderSize = exportComposition.renderSize
            let timeRange = assembled == nil ? PlatformMediaRange(start: range.lowerBound, duration: duration) : nil
            return runExport(.composition(exportComposition), fileType: .mp4, timeRange: timeRange, optimizeForNetwork: true,
                             retaining: (file, note, collage, soundtrack), subscriber: subscriber) { result in
                let outputSource: PlatformMediaSource = .url(result.url)
                let selectedCover = adjustments.coverTime.map { max(0, min($0 - range.lowerBound, duration - 0.1)) }
                return (videoPreview(outputSource, at: selectedCover ?? 0) ?? videoPreview(outputSource)).flatMap {
                    exportedVideo(result, cover: $0, coverTime: selectedCover, size: renderSize, duration: duration,
                                  areas: (adjustments.link.map { [$0.area] } ?? []) + (canvas?.mediaAreas ?? []))
                }
            }
        } |> runOn(queue)
    }

    package static func reframedCrop(in size: CGSize, zoom: CGFloat, offset: CGPoint, translation: CGPoint, scale: CGFloat,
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

    package static func sourceToStoryTransform(size: CGSize, zoom: CGFloat, offset: CGPoint, framing: StoryCreationFraming?) -> CGAffineTransform {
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

    private static func framed(_ image: PlatformPicture, crop: CGRect, scale: CGFloat, angle: CGFloat, backdrop: PlatformPicture?) -> PlatformPicture {
        let center = CGPoint(x: image.extent.midX, y: image.extent.midY)
        let rotation = CGAffineTransform(translationX: center.x, y: center.y)
            .rotated(by: angle).translatedBy(x: -center.x, y: -center.y)
        let output = (angle == 0 ? image : image.transformed(by: AffineTransform(matching: rotation))).cropped(to: crop)
            .transformed(by: AffineTransform(matching: CGAffineTransform(translationX: -crop.minX, y: -crop.minY)))
            .transformed(by: AffineTransform(matching: CGAffineTransform(scaleX: scale, y: scale)))
        return backdrop.map { output.composited(over: $0) } ?? output
    }

    private static func enhanced(_ image: PlatformPicture, amount: CGFloat) -> PlatformPicture {
        guard amount != 0 else { return image }
        return image.applying(.colorControls(brightness: 0, contrast: 1 + amount * 0.3, saturation: 1 + amount * 0.4))
    }
}

private extension StoryCreationLink {
    func exportOverlay(size: CGSize) -> PlatformPicture? { overlay(size: size).map(storyPictures.picture) }
}
