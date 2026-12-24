import Foundation
import LoomCore; import LoomGeometry; import PlatformServices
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
    static let renderer = Platform.current.pictures.renderer(managesColor: false)

    static func picture(_ image: LoomPixelImage) -> PlatformPicture { Platform.current.pictures.picture(PlatformImage(image)) }

    static func components(_ hex: UInt32?) -> SIMD3<Double> {
        SIMD3([16, 8, 0].map { Double(((hex ?? 0) >> $0) & 0xff) / 255 })
    }

    static func value(_ tool: EditVideoTool, in tools: [EditVideoTool: Int]) -> Double {
        return Double(tools[tool] ?? 0) / 100.0
    }

    static func adjust(_ image: PlatformPicture, tools: [EditVideoTool: Int], tint: EditVideoTint, enhance: PlatformPictureEnhancer?) -> PlatformPicture {
        var result = image
        let extent = image.extent
        let enhanceValue = value(.enhance, in: tools)
        if enhanceValue > 0.005, let enhance {
            result = image.applying(.dissolve(enhance.enhance(image).cropped(to: extent), amount: enhanceValue)).cropped(to: extent)
        }
        var adjustments = PlatformPictureAdjustments()
        adjustments.shadows = value(.shadows, in: tools)
        adjustments.highlights = value(.highlights, in: tools)
        adjustments.contrast = value(.contrast, in: tools)
        adjustments.fade = value(.fade, in: tools)
        adjustments.saturation = value(.saturation, in: tools)
        adjustments.exposure = value(.exposure, in: tools)
        adjustments.warmth = value(.warmth, in: tools)
        adjustments.vignette = value(.vignette, in: tools)
        adjustments.shadowsTint = tint.shadowsColor == nil ? 0 : Double(tint.shadowsIntensity) / 100
        adjustments.highlightsTint = tint.highlightsColor == nil ? 0 : Double(tint.highlightsIntensity) / 100
        adjustments.shadowsColor = components(tint.shadowsColor)
        adjustments.highlightsColor = components(tint.highlightsColor)
        return result.applying(.adjustments(adjustments))
    }

    static func orient(_ image: PlatformPicture, _ orientation: EditVideoOrientation) -> PlatformPicture {
        let extent = image.extent
        let width = extent.width
        let height = extent.height
        let outWidth = orientation.swapsSides ? height : width
        let outHeight = orientation.swapsSides ? width : height
        var transform = CGAffineTransform(translationX: outWidth / 2.0, y: outHeight / 2.0)
        if orientation.mirrored {
            transform = transform.scaledBy(x: -1.0, y: 1.0)
        }
        transform = transform.rotated(by: CGFloat(orientation.degrees) * .pi / 180.0)
        transform = transform.translatedBy(x: -width / 2.0, y: -height / 2.0)
        let moved = image.transformed(by: AffineTransform(translationByX: -extent.minX, byY: -extent.minY))
        return moved.transformed(by: AffineTransform(m11: transform.a, m12: transform.b, m21: transform.c, m22: transform.d, tX: transform.tx, tY: transform.ty)).cropped(to: CGRect(x: 0, y: 0, width: outWidth, height: outHeight))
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
            let scaled = overlayImage.transformed(by: AffineTransform(m11: extent.width / overlayImage.extent.width, m12: 0, m21: 0, m22: extent.height / overlayImage.extent.height, tX: extent.minX, tY: extent.minY))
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
        guard let frame = Platform.current.mediaEditing?.frame(of: source, at: seconds, maximumSize: CGSize(width: 512, height: 512), tolerance: .infinity) else { return nil }
        return Platform.current.pictures.picture(frame).enhancer()
    }

    static func videoComposition(for source: PlatformMediaSource, spec: EditVideoRenderSpec, renderSize: CGSize, preview: Bool = false) -> PlatformVideoComposition? {
        guard let media = Platform.current.mediaEditing else { return nil }
        let enhance = (spec.tools[.enhance] ?? 0) > 0 ? enhancer(for: source, at: preview ? spec.trimStart : 0) : nil
        let fixedRate = !preview && (spec.hasAdjustments || spec.overlay != nil || spec.overlayAtTime != nil)
        return media.makePictureComposition(of: source, renderSize: renderSize, frameDuration: fixedRate ? (1, 30) : nil, renderer: renderer) {
            render($0, spec: spec, enhance: enhance, outputSize: preview ? nil : renderSize, time: $1)
        }
    }
}

enum EditVideoExport {
    static let minimumTrimDuration: Double = 1.0
    static let minimumTrimmableDuration: Double = 1.5
    static let epsilon: Double = 0.01

    static func displaySize(_ info: PlatformMediaInfo?) -> CGSize {
        info.flatMap { $0.hasVideo ? $0.orientedSize : nil } ?? CGSize(width: 16, height: 9)
    }

    static func trimmedComposition(_ spec: EditVideoRenderSpec) -> PlatformVideoComposition? {
        Platform.current.mediaEditing?.trimmedVideo(url: spec.url, start: spec.trimStart, end: spec.trimEnd, includeAudio: !spec.isMuted)
    }

    static func outputDimensions(_ spec: EditVideoRenderSpec, display: CGSize) -> CGSize {
        if spec.needsRender {
            return EditVideoRenderer.outputSize(display: display, spec: spec)
        }
        return CGSize(width: floor(display.width), height: floor(display.height))
    }

    static func still(_ url: URL, at seconds: Double) -> LoomPixelImage? {
        Platform.current.mediaEditing?.frame(of: .url(url), at: seconds, maximumSize: CGSize(width: 1920, height: 1920), tolerance: 0)?.cgImage
    }

    static func frame(_ spec: EditVideoRenderSpec, maxSide: CGFloat) -> LoomPixelImage? {
        guard let still = still(spec.url, at: spec.trimStart) else { return nil }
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
        fileExport(spec, render: false)
    }

    static func reencode(_ spec: EditVideoRenderSpec) -> Signal<URL?, NoError> {
        fileExport(spec, render: true)
    }

    private static func fileExport(_ spec: EditVideoRenderSpec, render: Bool) -> Signal<URL?, NoError> {
        Signal { subscriber in
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("edited_video_\(UUID().uuidString).mp4")
            let finished = Atomic<Bool>(value: false)
            let complete: (URL?) -> Void = { result in
                if result == nil { try? FileManager.default.removeItem(at: url) }
                guard !finished.swap(true) else {
                    if let result { try? FileManager.default.removeItem(at: result) }
                    return
                }
                subscriber.putNext(result)
                subscriber.putCompletion()
            }
            guard let media = Platform.current.mediaEditing, let composition = trimmedComposition(spec) else {
                complete(nil)
                return EmptyDisposable
            }
            let operation: PlatformCancellable
            if render {
                guard let format = ReencodeFormat(spec, composition: composition) else {
                    complete(nil)
                    return EmptyDisposable
                }
                let quality = format.quality
                let audio = PlatformAACEncoderConfiguration(outputSampleRate: 44100, outputChannels: quality.audioChannels, bitRate: quality.audioBitrate)
                operation = media.transcode(format.composition, to: url, videoBitRate: quality.videoBitrate, audio: audio) { complete($0 ? url : nil) }
            } else {
                operation = media.passthrough(composition, to: url, completion: complete)
            }
            return ActionDisposable {
                if !finished.swap(true) { operation.cancel() }
            }
        } |> runOn(.concurrentDefaultQueue())
    }

    private struct ReencodeFormat {
        let composition: PlatformVideoComposition
        let outputSize: CGSize
        let quality: EditVideoQuality

        init?(_ spec: EditVideoRenderSpec, composition: PlatformVideoComposition) {
            let display = displaySize(Platform.current.mediaEditing?.inspect(url: spec.url))
            let size = EditVideoRenderer.outputSize(display: display, spec: spec)
            guard let rendered = EditVideoRenderer.videoComposition(for: .composition(composition), spec: spec, renderSize: size) else { return nil }
            self.composition = rendered
            outputSize = size
            quality = spec.quality ?? EditVideoQuality.bestAvailable(for: display)
        }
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
            guard let composition = trimmedComposition(spec), let format = ReencodeFormat(spec, composition: composition),
                  let reader = Platform.current.mediaEditing?.makeSampleReader(for: format.composition, audioChannels: format.quality.audioChannels) else {
                fail()
                return EmptyDisposable
            }
            let configuration = EditVideoStreamingConfiguration(
                videoBitRate: format.quality.videoBitrate, audioBitRate: format.quality.audioBitrate, audioChannels: format.quality.audioChannels,
                dimensions: format.outputSize, frameRate: reader.frameRate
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
            guard reader.start(), writer.startWriting() else {
                reader.cancel()
                writer.cancelWriting()
                fail()
                return EmptyDisposable
            }
            writer.startSession(at: 0)
            let queue = DispatchQueue(label: "org.telegram.editVideo.streaming")
            let remaining = Atomic<Int>(value: reader.hasAudio ? 2 : 1)
            let finish: () -> Void = {
                guard !stopped.with({ $0 }), !reader.failed else {
                    reader.cancel()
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
            func drain(_ track: PlatformMediaTrack, ready: () -> Bool, append: (AnyObject) -> Bool, markFinished: () -> Void) {
                switch reader.drain(track, ready: ready, cancelled: { stopped.with { $0 } }, append: append) {
                case .waiting: return
                case .cancelled: markFinished()
                case .failed:
                    _ = stopped.swap(true)
                    reader.cancel()
                    writer.cancelWriting()
                    markFinished()
                    fail()
                case .finished:
                    markFinished()
                    if remaining.modify({ $0 - 1 }) == 0 { finish() }
                }
            }
            writer.requestVideoDataWhenReady(on: queue) {
                drain(.video, ready: { writer.isReadyForMoreVideoData }, append: writer.appendVideoBuffer,
                      markFinished: writer.markVideoAsFinished)
            }
            if reader.hasAudio {
                writer.requestAudioDataWhenReady(on: queue) {
                    drain(.audio, ready: { writer.isReadyForMoreAudioData }, append: writer.appendAudioBuffer,
                          markFinished: writer.markAudioAsFinished)
                }
            }
            return ActionDisposable {
                if !finished.swap(true) {
                    _ = stopped.swap(true)
                    reader.cancel()
                    writer.cancelWriting()
                    writer.onFileGrowth = nil
                    try? FileManager.default.removeItem(at: url)
                }
            }
        } |> runOn(.concurrentDefaultQueue())
    }
}
