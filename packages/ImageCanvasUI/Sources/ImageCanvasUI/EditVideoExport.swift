import Foundation
import LoomCore
import PlatformServices
import SwiftSignalKit
import TelegramMediaImages

public enum EditVideoTool: String, CaseIterable, Equatable {
    case enhance
    case exposure
    case contrast
    case saturation
    case warmth
    case fade
    case highlights
    case shadows
    case vignette
}

public struct EditVideoTint: Equatable {
    public var shadowsColor: UInt32?
    public var shadowsIntensity: Int
    public var highlightsColor: UInt32?
    public var highlightsIntensity: Int

    public init(shadowsColor: UInt32? = nil, shadowsIntensity: Int = 50, highlightsColor: UInt32? = nil, highlightsIntensity: Int = 50) {
        self.shadowsColor = shadowsColor
        self.shadowsIntensity = shadowsIntensity
        self.highlightsColor = highlightsColor
        self.highlightsIntensity = highlightsIntensity
    }

    public var isDefault: Bool {
        return shadowsColor == nil && highlightsColor == nil
    }
}

public enum EditVideoQuality: Int, CaseIterable, Equatable {
    case veryLow = 1
    case low
    case medium
    case high
    case veryHigh

    private var profile: (maxSide: CGFloat, videoBitrate: Int, resolution: Int) {
        switch self {
        case .veryLow: return (480, 400_000, 240)
        case .low: return (640, 700_000, 360)
        case .medium: return (848, 1_600_000, 480)
        case .high: return (1280, 3_000_000, 720)
        case .veryHigh: return (1920, 6_600_000, 1080)
        }
    }

    public var maxSide: CGFloat { profile.maxSide }
    public var videoBitrate: Int { profile.videoBitrate }
    public var audioChannels: Int { self == .veryLow || self == .low ? 1 : 2 }
    public var audioBitrate: Int { audioChannels == 1 ? 32_000 : 64_000 }
    var resolution: Int { profile.resolution }

    public static func bestAvailable(for size: CGSize) -> EditVideoQuality {
        let side = max(size.width, size.height)
        for quality in EditVideoQuality.allCases.reversed() where quality != .veryLow {
            if quality.maxSide <= side {
                return quality
            }
        }
        return .low
    }
}

public struct EditVideoOrientation: Equatable {
    public var degrees: Int
    public var mirrored: Bool

    public init(degrees: Int, mirrored: Bool) {
        self.degrees = degrees
        self.mirrored = mirrored
    }

    public static let up = EditVideoOrientation(degrees: 0, mirrored: false)

    var swapsSides: Bool {
        return degrees == 90 || degrees == -90
    }
}

struct EditVideoRenderSpec {
    public var url: URL
    var trimStart: Double
    var trimEnd: Double
    var isMuted: Bool
    var tools: [EditVideoTool: Int]
    var tint: EditVideoTint
    var orientation: EditVideoOrientation
    var crop: CGRect?
    var overlay: LoomPixelImage?
    var overlayAtTime: ((Double) -> LoomPixelImage?)?
    var quality: EditVideoQuality?

    init(url: URL, trimStart: Double, trimEnd: Double, isMuted: Bool, tools: [EditVideoTool: Int] = [:], tint: EditVideoTint = EditVideoTint(), orientation: EditVideoOrientation = .up, crop: CGRect? = nil, overlay: LoomPixelImage? = nil, quality: EditVideoQuality? = nil, overlayAtTime: ((Double) -> LoomPixelImage?)? = nil) {
        self.url = url
        self.trimStart = trimStart
        self.trimEnd = trimEnd
        self.isMuted = isMuted
        self.tools = tools
        self.tint = tint
        self.orientation = orientation
        self.crop = crop
        self.overlay = overlay
        self.overlayAtTime = overlayAtTime
        self.quality = quality
    }

    var hasAdjustments: Bool {
        return tools.values.contains(where: { $0 != 0 }) || !tint.isDefault
    }

    var needsRender: Bool {
        return hasAdjustments || orientation != .up || crop != nil || overlay != nil || overlayAtTime != nil || quality != nil
    }
}

enum EditVideoRenderer {
    private static let source = """
    float editSigmoid(float value, float strength) {
        float t = 1.0 / (1.0 - strength);
        if (value > 0.5) {
            return 1.0 - pow(2.0 - 2.0 * value, t) * 0.5;
        }
        return pow(2.0 * value, t) * 0.5;
    }
    vec3 editRaiseShadows(vec3 c) {
        return -0.003671 * c * c * c + 0.3842 * c * c + 0.3764 * c + 0.2515;
    }
    kernel vec4 editAdjustments(__sample s, vec4 a, vec4 b, vec4 tint, vec3 shadowsTint, vec3 highlightsTint, vec2 size) {
        float shadows = a.x;
        float highlights = a.y;
        float contrast = a.z;
        float fade = a.w;
        float saturation = b.x;
        float exposure = b.y;
        float warmth = b.z;
        float vignette = b.w;
        float epsilon = 0.005;
        vec3 result = clamp(s.rgb, 0.0, 1.0);
        if (abs(highlights) > epsilon || abs(shadows) > epsilon) {
            float mappedHighlights = highlights * 0.75 + 1.0;
            float mappedShadows = shadows * 0.55 + 1.0;
            float l = dot(result, vec3(0.3, 0.3, 0.3));
            float shadow = clamp((pow(l, 1.0 / mappedShadows) - 0.76 * pow(l, 2.0 / mappedShadows)) - l, 0.0, 1.0);
            float highlight = clamp((1.0 - (pow(1.0 - l, 1.0 / (2.0 - mappedHighlights)) - 0.8 * pow(1.0 - l, 2.0 / (2.0 - mappedHighlights)))) - l, -1.0, 0.0);
            vec3 hs = l > 0.00001 ? (l + shadow + highlight) * (result / l) : result;
            float cl = (l - 0.5) * 1.5 + 0.5;
            hs = mix(hs, vec3(1.0), cl * cl * cl * (clamp(mappedHighlights, 1.0, 2.0) - 1.0));
            float icl = 1.0 - cl;
            result = mix(hs, vec3(0.0), icl * icl * icl * (1.0 - clamp(mappedShadows, 0.0, 1.0)));
        }
        if (abs(contrast) > epsilon) {
            result = clamp((result - vec3(0.5)) * (contrast * 0.3 + 1.0) + vec3(0.5), 0.0, 1.0);
        }
        if (abs(fade) > epsilon) {
            vec3 curve = -0.9772 * result * result * result + 1.708 * result * result - 0.1603 * result + 0.2878;
            vec3 faded = result + (curve - result) * 0.9;
            result = result * (1.0 - fade) + faded * fade;
        }
        if (abs(saturation) > epsilon) {
            float mapped = saturation > 0.0 ? saturation * 1.05 : saturation;
            mapped += 1.0;
            float luminance = dot(result, vec3(0.2126, 0.7152, 0.0722));
            result = clamp(mix(vec3(luminance), result, mapped), 0.0, 1.0);
        }
        if (abs(tint.x) > epsilon) {
            vec3 raised = editRaiseShadows(result);
            vec3 tinted = mix(result, raised, shadowsTint);
            result = clamp(mix(result, tinted, tint.x * 2.0), 0.0, 1.0);
        }
        if (abs(tint.y) > epsilon) {
            vec3 lowered = vec3(1.0) - editRaiseShadows(vec3(1.0) - result);
            vec3 tinted = mix(result, lowered, vec3(1.0) - highlightsTint);
            result = clamp(mix(result, tinted, tint.y * 2.0), 0.0, 1.0);
        }
        if (abs(exposure) > epsilon) {
            float mag = exposure * 1.045;
            float power = 1.0 + abs(mag);
            if (mag < 0.0) {
                power = 1.0 / power;
            }
            result = vec3(1.0) - pow(max(vec3(1.0) - result, vec3(0.0)), vec3(power));
        }
        if (abs(warmth) > epsilon) {
            vec3 yuvVector = warmth > 0.0 ? vec3(0.1765, -0.1255, 0.0902) : -vec3(0.0588, 0.1569, -0.1255);
            float y = 0.299 * result.r + 0.587 * result.g + 0.114 * result.b;
            vec3 yuv = vec3(y, (result.b - y) / 1.772, (result.r - y) / 1.402);
            yuv += 0.375 * warmth * sin(y * 3.14159) * yuvVector;
            result = vec3(1.402 * yuv.z + yuv.x, yuv.x - (0.299 * 1.402 / 0.587) * yuv.z - (0.114 * 1.772 / 0.587) * yuv.y, 1.772 * yuv.y + yuv.x);
        }
        if (abs(vignette) > epsilon) {
            vec2 uv = destCoord() / size;
            float distance = length(uv - vec2(0.5)) / sqrt(0.5);
            float mag = editSigmoid(distance * 0.7, 0.62) * vignette * 0.645;
            result = mix(pow(max(result, vec3(0.0)), vec3(1.0 / (1.0 - mag))), vec3(0.0), mag * mag);
        }
        return vec4(result, s.a);
    }
    """

    private static let program = Platform.current.pictures.program(source)
    static let renderer = Platform.current.pictures.renderer(managesColor: false)

    static func picture(_ image: LoomPixelImage) -> PlatformPicture { Platform.current.pictures.picture(PlatformImage(image)) }

    static func components(_ hex: UInt32?) -> PlatformPictureArgument {
        .vector([16, 8, 0].map { CGFloat(((hex ?? 0) >> $0) & 0xff) / 255.0 })
    }

    static func value(_ tool: EditVideoTool, in tools: [EditVideoTool: Int]) -> CGFloat {
        return CGFloat(tools[tool] ?? 0) / 100.0
    }

    static func adjust(_ image: PlatformPicture, tools: [EditVideoTool: Int], tint: EditVideoTint, enhance: PlatformPictureEnhancer?) -> PlatformPicture {
        var result = image
        let extent = image.extent
        let enhanceValue = value(.enhance, in: tools)
        if enhanceValue > 0.005, let enhance {
            result = image.applying(.dissolve(enhance.enhance(image).cropped(to: extent), amount: enhanceValue)).cropped(to: extent)
        }
        let others = EditVideoTool.allCases.filter { $0 != .enhance }
        guard let program, others.contains(where: { (tools[$0] ?? 0) != 0 }) || !tint.isDefault else {
            return result
        }
        let a = [.shadows, .highlights, .contrast, .fade].map { value($0, in: tools) }
        let b = [.saturation, .exposure, .warmth, .vignette].map { value($0, in: tools) }
        let shadowsIntensity = tint.shadowsColor == nil ? 0 : CGFloat(tint.shadowsIntensity) / 100.0
        let highlightsIntensity = tint.highlightsColor == nil ? 0 : CGFloat(tint.highlightsIntensity) / 100.0
        let shifted = result.transformed(by: AffineTransform(translationByX: -extent.minX, byY: -extent.minY))
        guard let output = program.apply(in: shifted.extent, [.picture(shifted), .vector(a), .vector(b), .vector([shadowsIntensity, highlightsIntensity, 0, 0]),
            components(tint.shadowsColor), components(tint.highlightsColor), .vector([extent.width, extent.height])]) else {
            return result
        }
        return output.transformed(by: AffineTransform(translationByX: extent.minX, byY: extent.minY))
    }

    static func orient(_ image: PlatformPicture, _ orientation: EditVideoOrientation) -> PlatformPicture {
        let extent = image.extent
        let width = extent.width
        let height = extent.height
        let outWidth = orientation.swapsSides ? height : width
        let outHeight = orientation.swapsSides ? width : height
        var transform = AffineTransform(translationByX: outWidth / 2.0, byY: outHeight / 2.0)
        if orientation.mirrored {
            transform.scale(x: -1.0, y: 1.0)
        }
        transform.rotate(byRadians: CGFloat(orientation.degrees) * .pi / 180.0)
        transform.translate(x: -width / 2.0, y: -height / 2.0)
        let moved = image.transformed(by: AffineTransform(translationByX: -extent.minX, byY: -extent.minY))
        return moved.transformed(by: transform).cropped(to: CGRect(x: 0, y: 0, width: outWidth, height: outHeight))
    }

    static func cropRect(_ crop: CGRect?, in size: CGSize) -> CGRect {
        guard let crop = crop else {
            return CGRect(origin: .zero, size: size)
        }
        let width = (crop.width * size.width).rounded()
        let height = (crop.height * size.height).rounded()
        let rect = CGRect(x: (crop.minX * size.width).rounded(), y: ((1.0 - crop.maxY) * size.height).rounded(), width: width, height: height)
        return rect.intersection(CGRect(origin: .zero, size: size))
    }

    static func croppedSize(display: CGSize, spec: EditVideoRenderSpec) -> CGSize {
        let oriented = spec.orientation.swapsSides ? CGSize(width: display.height, height: display.width) : display
        let rect = cropRect(spec.crop, in: oriented)
        return CGSize(width: max(1, rect.width), height: max(1, rect.height))
    }

    static func outputSize(display: CGSize, spec: EditVideoRenderSpec) -> CGSize {
        let cropped = croppedSize(display: display, spec: spec)
        let quality = spec.quality ?? EditVideoQuality.bestAvailable(for: display)
        let scale = min(1.0, quality.maxSide / max(cropped.width, cropped.height))
        let width = max(16, floor(cropped.width * scale / 16.0) * 16.0)
        let height = max(2, (width * cropped.height / cropped.width / 2.0).rounded() * 2.0)
        return CGSize(width: width, height: height)
    }

    static func render(_ source: PlatformPicture, spec: EditVideoRenderSpec, enhance: PlatformPictureEnhancer?, outputSize: CGSize?, time: Double = 0) -> PlatformPicture {
        var image = adjust(source, tools: spec.tools, tint: spec.tint, enhance: enhance)
        if let overlay = spec.overlayAtTime?(time) ?? spec.overlay {
            let extent = image.extent
            let overlayImage = picture(overlay)
            var overlayTransform = AffineTransform(scaleByX: extent.width / overlayImage.extent.width, byY: extent.height / overlayImage.extent.height)
            overlayTransform.append(AffineTransform(translationByX: extent.minX, byY: extent.minY))
            let scaled = overlayImage.transformed(by: overlayTransform)
            image = scaled.composited(over: image).cropped(to: extent)
        }
        image = orient(image, spec.orientation)
        let oriented = image.extent.size
        let rect = cropRect(spec.crop, in: oriented)
        image = image.cropped(to: rect).transformed(by: AffineTransform(translationByX: -rect.minX, byY: -rect.minY))
        if let outputSize = outputSize, rect.width > 0, rect.height > 0 {
            image = image.transformed(by: AffineTransform(scaleByX: outputSize.width / rect.width, byY: outputSize.height / rect.height))
            image = image.cropped(to: CGRect(origin: .zero, size: outputSize))
        }
        return image
    }

    static func enhancer(for source: PlatformMediaSource, at seconds: Double) -> PlatformPictureEnhancer? {
        guard let frame = Platform.current.mediaEditing?.frame(of: source, at: seconds, maximumSize: CGSize(width: 512, height: 512), tolerance: 0) else {
            return nil
        }
        return Platform.current.pictures.picture(frame).enhancer()
    }

    static func videoComposition(for source: PlatformMediaSource, spec: EditVideoRenderSpec, outputSize: CGSize?, enhanceAt seconds: Double = 0) -> PlatformVideoComposition? {
        guard let media = Platform.current.mediaEditing else { return nil }
        let enhance = (spec.tools[.enhance] ?? 0) > 0 ? enhancer(for: source, at: seconds) : nil
        let display: CGSize
        switch source {
        case let .url(url):
            display = EditVideoExport.displaySize(of: url)
        case let .composition(composition):
            display = composition.renderSize
        }
        let renderSize = outputSize ?? croppedSize(display: display, spec: spec)
        let frameDuration: (value: Int64, timescale: Int32)? = outputSize != nil && (spec.hasAdjustments || spec.overlay != nil || spec.overlayAtTime != nil) ? (1, 30) : nil
        return media.makePictureComposition(of: source, renderSize: renderSize, frameDuration: frameDuration, renderer: renderer) {
            render($0, spec: spec, enhance: enhance, outputSize: outputSize, time: $1)
        }
    }
}

enum EditVideoExport {
    static let minimumTrimDuration: Double = 1.0
    static let minimumTrimmableDuration: Double = 1.5
    static let epsilon: Double = 0.01

    static func displaySize(of url: URL) -> CGSize {
        guard let info = Platform.current.mediaEditing?.inspect(url: url), info.hasVideo else {
            return CGSize(width: 16, height: 9)
        }
        return info.orientedSize
    }

    static func trimmedComposition(_ spec: EditVideoRenderSpec) -> PlatformVideoComposition? {
        guard let media = Platform.current.mediaEditing,
              let info = media.inspect(url: spec.url), info.hasVideo, info.duration > 0 else {
            return nil
        }
        let start = max(0, spec.trimStart)
        let end = min(spec.trimEnd, info.duration)
        guard end > start else {
            return nil
        }
        let range = PlatformMediaRange(start: start, end: end)
        let builder = media.makeCompositionBuilder()
        guard builder.insertVideo(from: spec.url, range: range, at: 0, intoTrack: nil, preserveTransform: true) != nil else {
            return nil
        }
        if !spec.isMuted {
            _ = builder.insertAudio(from: spec.url, range: range, at: 0, intoTrack: nil, preferAAC: true)
        }
        return builder.build()
    }

    static func outputDimensions(_ spec: EditVideoRenderSpec, display: CGSize) -> CGSize {
        if spec.needsRender {
            return EditVideoRenderer.outputSize(display: display, spec: spec)
        }
        return CGSize(width: floor(display.width), height: floor(display.height))
    }

    static func still(url: URL, at seconds: Double) -> LoomPixelImage? {
        Platform.current.mediaEditing?.frame(of: .url(url), at: seconds, maximumSize: CGSize(width: 1920, height: 1920), tolerance: 0)?.cgImage
    }

    static func frame(_ spec: EditVideoRenderSpec, maxSide: CGFloat) -> LoomPixelImage? {
        guard let still = still(url: spec.url, at: spec.trimStart) else {
            return nil
        }
        let enhance = (spec.tools[.enhance] ?? 0) > 0 ? EditVideoRenderer.enhancer(for: .url(spec.url), at: spec.trimStart) : nil
        var image = EditVideoRenderer.render(EditVideoRenderer.picture(still), spec: spec, enhance: enhance, outputSize: nil)
        let size = image.extent.size
        guard size.width > 0, size.height > 0 else {
            return nil
        }
        let scale = min(1.0, maxSide / max(size.width, size.height))
        let target = CGSize(width: max(1, floor(size.width * scale)), height: max(1, floor(size.height * scale)))
        image = image.transformed(by: AffineTransform(scaleByX: target.width / size.width, byY: target.height / size.height))
        return EditVideoRenderer.renderer.image(image, in: CGRect(origin: .zero, size: target))?.cgImage
    }

    static func exportProgressively(_ spec: EditVideoRenderSpec, to url: URL, useStreamingWriter: Bool = true) -> Signal<PendingVideoRenderEvent, NoError> {
        return Signal { subscriber in
            guard url.standardizedFileURL != spec.url.standardizedFileURL else {
                subscriber.putNext(.completed(false))
                subscriber.putCompletion()
                return EmptyDisposable
            }
            try? FileManager.default.removeItem(at: url)
            let cancelled = Atomic<Bool>(value: false)
            let exposedBody = Atomic<Bool>(value: false)
            let result: Signal<URL?, NoError>
            if useStreamingWriter, spec.needsRender {
                result = streamingReencode(spec, fileGrowth: { path, size, headerSize in
                    if size > PendingVideoRenderEvent.minimumStreamingSize {
                        _ = exposedBody.swap(true)
                    }
                    subscriber.putNext(.progress(path: path, size: size, headerSize: headerSize))
                }) |> mapToSignal { value -> Signal<URL?, NoError> in
                    if value == nil && !exposedBody.with({ $0 }) {
                        return reencode(spec)
                    }
                    return .single(value)
                }
            } else {
                result = spec.needsRender ? reencode(spec) : passthrough(spec)
            }
            let disposable = result.start(next: { result in
                guard !cancelled.with({ $0 }) else {
                    if let result { try? FileManager.default.removeItem(at: result) }
                    return
                }
                guard let result else {
                    subscriber.putNext(.completed(false))
                    subscriber.putCompletion()
                    return
                }
                do {
                    try? FileManager.default.removeItem(at: url)
                    try FileManager.default.moveItem(at: result, to: url)
                    if cancelled.with({ $0 }) {
                        try? FileManager.default.removeItem(at: url)
                        return
                    }
                    subscriber.putNext(.completed(true))
                } catch {
                    try? FileManager.default.removeItem(at: result)
                    subscriber.putNext(.completed(false))
                }
                subscriber.putCompletion()
            })
            return ActionDisposable {
                _ = cancelled.swap(true)
                disposable.dispose()
            }
        }
    }

    static func passthrough(_ spec: EditVideoRenderSpec) -> Signal<URL?, NoError> {
        return Signal { subscriber in
            guard let media = Platform.current.mediaEditing, let composition = trimmedComposition(spec) else {
                subscriber.putNext(nil)
                subscriber.putCompletion()
                return EmptyDisposable
            }
            let directory = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            let prefix = "edited_video_\(Int64.random(in: 0 ... Int64.max))"
            let task = media.exportPassthrough(.composition(composition), toDirectory: directory, filenamePrefix: prefix, optimizeForNetwork: true) { url in
                subscriber.putNext(url)
                subscriber.putCompletion()
            }
            return ActionDisposable {
                task.cancel()
            }
        } |> runOn(.concurrentDefaultQueue())
    }

    static func streamingReencode(_ spec: EditVideoRenderSpec, fileGrowth: @escaping (String, Int64, Int64) -> Void) -> Signal<URL?, NoError> {
        return Signal { subscriber in
            let url = URL(fileURLWithPath: NSTemporaryDirectory() + "edited_video_stream_\(Int64.random(in: 0 ... Int64.max)).mp4")
            let stopped = Atomic<Bool>(value: false)
            let finished = Atomic<Bool>(value: false)
            let fail: () -> Void = {
                guard !finished.swap(true) else { return }
                try? FileManager.default.removeItem(at: url)
                subscriber.putNext(nil)
                subscriber.putCompletion()
            }
            let display = displaySize(of: spec.url)
            let outputSize = EditVideoRenderer.outputSize(display: display, spec: spec)
            let quality = spec.quality ?? EditVideoQuality.bestAvailable(for: display)
            guard let media = Platform.current.mediaEditing,
                  let composition = trimmedComposition(spec),
                  let rendered = EditVideoRenderer.videoComposition(for: .composition(composition), spec: spec, outputSize: outputSize),
                  let reader = media.makeSampleReader(for: .composition(rendered), audioChannels: spec.isMuted ? nil : quality.audioChannels) else {
                fail()
                return EmptyDisposable
            }
            let configuration = EditVideoStreamingConfiguration(
                videoBitRate: quality.videoBitrate, audioBitRate: quality.audioBitrate, audioChannels: quality.audioChannels,
                dimensions: outputSize, frameRate: reader.nominalFrameRate
            )
            let writer = EditVideoStreamingWriter(expectedDuration: composition.duration)
            writer.setup(configuration: configuration, outputPath: url.path)
            writer.setupVideoInput(configuration: configuration)
            if reader.hasAudio { writer.enableAudio() }
            writer.onFileGrowth = { size, headerSize in
                if !stopped.with({ $0 }), !finished.with({ $0 }) {
                    fileGrowth(url.path, size, headerSize)
                }
            }
            guard reader.startReading(), writer.startWriting() else {
                reader.cancelReading()
                writer.cancelWriting()
                fail()
                return EmptyDisposable
            }
            writer.startSession(at: 0)
            let queue = DispatchQueue(label: "org.telegram.editVideo.streaming")
            let remaining = Atomic<Int>(value: reader.hasAudio ? 2 : 1)
            let finish: () -> Void = {
                guard !stopped.with({ $0 }), !reader.didFailOrCancel else {
                    reader.cancelReading()
                    writer.cancelWriting()
                    fail()
                    return
                }
                writer.finishWriting {
                    guard !stopped.with({ $0 }), writer.status == .completed, !writer.wroteMoovAtEnd else { fail(); return }
                    guard !finished.swap(true) else { return }
                    subscriber.putNext(url)
                    subscriber.putCompletion()
                }
            }
            func drain(
                next: () -> AnyObject?,
                ready: () -> Bool,
                append: (AnyObject) -> Bool,
                markFinished: () -> Void
            ) {
                while ready() {
                    guard !stopped.with({ $0 }), reader.isReading, let buffer = next() else {
                        markFinished()
                        if remaining.modify({ $0 - 1 }) == 0 { finish() }
                        return
                    }
                    guard append(buffer) else {
                        _ = stopped.swap(true)
                        reader.cancelReading()
                        writer.cancelWriting()
                        fail()
                        return
                    }
                }
            }
            writer.requestVideoDataWhenReady(on: queue) {
                drain(next: reader.nextVideoSample, ready: { writer.isReadyForMoreVideoData }, append: writer.appendVideoBuffer,
                      markFinished: writer.markVideoAsFinished)
            }
            if reader.hasAudio {
                writer.requestAudioDataWhenReady(on: queue) {
                    drain(next: reader.nextAudioSample, ready: { writer.isReadyForMoreAudioData }, append: writer.appendAudioBuffer,
                          markFinished: writer.markAudioAsFinished)
                }
            }
            return ActionDisposable {
                if !finished.swap(true) {
                    _ = stopped.swap(true)
                    reader.cancelReading()
                    writer.cancelWriting()
                    writer.onFileGrowth = nil
                    try? FileManager.default.removeItem(at: url)
                }
            }
        } |> runOn(.concurrentDefaultQueue())
    }

    static func reencode(_ spec: EditVideoRenderSpec) -> Signal<URL?, NoError> {
        return Signal { subscriber in
            let url = URL(fileURLWithPath: NSTemporaryDirectory() + "edited_video_\(Int64.random(in: 0 ... Int64.max)).mp4")
            let display = displaySize(of: spec.url)
            let outputSize = EditVideoRenderer.outputSize(display: display, spec: spec)
            let quality = spec.quality ?? EditVideoQuality.bestAvailable(for: display)
            guard let media = Platform.current.mediaEditing,
                  let composition = trimmedComposition(spec),
                  let rendered = EditVideoRenderer.videoComposition(for: .composition(composition), spec: spec, outputSize: outputSize) else {
                try? FileManager.default.removeItem(at: url)
                subscriber.putNext(nil)
                subscriber.putCompletion()
                return EmptyDisposable
            }
            let configuration = PlatformVideoReencodeConfiguration(
                outputSize: outputSize,
                videoBitrate: quality.videoBitrate,
                audioChannels: quality.audioChannels,
                audioBitrate: quality.audioBitrate,
                includeAudio: !spec.isMuted,
                optimizeForNetwork: true
            )
            let task = media.reencode(.composition(rendered), to: url, configuration: configuration) { ok in
                if ok {
                    subscriber.putNext(url)
                } else {
                    try? FileManager.default.removeItem(at: url)
                    subscriber.putNext(nil)
                }
                subscriber.putCompletion()
            }
            return ActionDisposable {
                task.cancel()
            }
        } |> runOn(.concurrentDefaultQueue())
    }
}
