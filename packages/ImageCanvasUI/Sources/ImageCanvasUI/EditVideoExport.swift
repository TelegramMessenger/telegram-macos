import Foundation
import LoomCore; import LoomGeometry; import PlatformServices
import MediaDecodeXPC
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
    public var shadowsIntensity = 50
    public var highlightsColor: UInt32?
    public var highlightsIntensity = 50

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
    var tools: [EditVideoTool: Int] = [:]
    var tint = EditVideoTint()
    var orientation = EditVideoOrientation.up
    var crop: CGRect?
    var overlay: LoomPixelImage?
    var quality: EditVideoQuality?

    var hasAdjustments: Bool {
        return tools.values.contains(where: { $0 != 0 }) || !tint.isDefault
    }

    var needsRender: Bool {
        return hasAdjustments || orientation != .up || crop != nil || overlay != nil || quality != nil
    }
}

enum EditVideoRenderer {
    private struct CachedRenderer {
        weak var platform: PlatformServicing?
        let renderer: PlatformPictureRenderer
    }
    private static let cached = Atomic<CachedRenderer?>(value: nil)
    static var renderer: PlatformPictureRenderer {
        let platform = Platform.current
        if let value = cached.with({ $0 }), value.platform === platform { return value.renderer }
        let renderer = platform.pictures.renderer(managesColor: false)
        _ = cached.swap(CachedRenderer(platform: platform, renderer: renderer))
        return renderer
    }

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

    static func render(_ source: PlatformPicture, spec: EditVideoRenderSpec, enhance: PlatformPictureEnhancer?, outputSize: CGSize?) -> PlatformPicture {
        var image = adjust(source, tools: spec.tools, tint: spec.tint, enhance: enhance)
        if let overlay = spec.overlay {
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

    static func enhancing(_ source: PlatformMediaSource, at seconds: Double, for export: PlatformVideoComposition? = nil, isCancelled: @escaping () -> Bool = { false }) -> PlatformPicture? {
        Platform.current.mediaEditing?.frame(of: source, at: seconds, maximumSize: CGSize(width: 512, height: 512), tolerance: .infinity, for: export, isCancelled: isCancelled).map(Platform.current.pictures.picture)
    }

    static func videoComposition(for source: PlatformMediaSource, spec: EditVideoRenderSpec, renderSize: CGSize, preview: Bool = false, isCancelled: @escaping () -> Bool = { false }) -> PlatformVideoComposition? {
        guard let media = Platform.current.mediaEditing else { return nil }
        let enhance = Atomic<PlatformPictureEnhancer?>(value: nil), fixedRate = !preview && (spec.hasAdjustments || spec.overlay != nil)
        let composition = media.makePictureComposition(of: source, renderSize: renderSize, frameDuration: fixedRate ? (1, 30) : nil, renderer: renderer) { picture, _ in
            render(picture, spec: spec, enhance: enhance.with { $0 }, outputSize: preview ? nil : renderSize)
        }
        guard (spec.tools[.enhance] ?? 0) > 0 else { return composition }
        let enhancer = enhancing(source, at: preview ? spec.trimStart : 0, for: preview ? nil : composition, isCancelled: isCancelled)?.enhancer()
        _ = enhance.swap(enhancer)
        return preview || enhancer != nil ? composition : nil
    }
}

enum EditVideoExport {
    static let minimumTrimDuration: Double = 1.0
    static let minimumTrimmableDuration: Double = 1.5
    static let epsilon: Double = 0.01

    static func displaySize(_ info: PlatformMediaInfo?) -> CGSize {
        info.flatMap { $0.hasVideo ? $0.orientedSize : nil } ?? CGSize(width: 16, height: 9)
    }

    static func outputDimensions(_ spec: EditVideoRenderSpec, display: CGSize) -> CGSize {
        if spec.needsRender {
            return EditVideoRenderer.outputSize(display: display, spec: spec)
        }
        let size = Platform.current.mediaEditing?.passthroughSize(display) ?? display
        return CGSize(width: floor(size.width), height: floor(size.height))
    }

    static func still(_ url: URL, at seconds: Double, isCancelled: @escaping () -> Bool = { false }) -> LoomPixelImage? {
        Platform.current.mediaEditing?.frame(of: .url(url), at: seconds, maximumSize: CGSize(width: 1920, height: 1920), tolerance: 0, for: nil, isCancelled: isCancelled)?.cgImage
    }

    static func frame(_ spec: EditVideoRenderSpec, maxSide: CGFloat, isCancelled: @escaping () -> Bool) -> LoomPixelImage? {
        guard let still = still(spec.url, at: spec.trimStart, isCancelled: isCancelled) else { return nil }
        let enhance = (spec.tools[.enhance] ?? 0) > 0 ? EditVideoRenderer.enhancing(.url(spec.url), at: spec.trimStart, isCancelled: isCancelled)?.enhancer() : nil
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

    static func exportProgressively(_ spec: EditVideoRenderSpec, to url: URL, useStreamingWriter: Bool = true, deliver: ((PlatformMovieFile) -> Bool)? = nil) -> Signal<PendingVideoRenderEvent, NoError> {
        return Signal { subscriber in
            guard url.isFileURL, url.standardizedFileURL != spec.url.standardizedFileURL, !PlatformFiles.exists(url) else {
                subscriber.putNext(.completed(false))
                subscriber.putCompletion()
                return EmptyDisposable
            }
            let cancelled = Atomic<Bool>(value: false)
            let exposedBody = Atomic<Bool>(value: false)
            let stopped = { cancelled.with { $0 } }
            let result: Signal<PlatformMovieFile?, NoError>
            if useStreamingWriter, spec.needsRender {
                result = export(spec, render: true, growth: { path, size, headerSize in
                    if PendingVideoRenderEvent.hasBody(size: size, headerSize: headerSize) {
                        _ = exposedBody.swap(true)
                    }
                    subscriber.putNext(.progress(path: path, size: size, headerSize: headerSize))
                }, cancelled: stopped) |> mapToSignal { value -> Signal<PlatformMovieFile?, NoError> in
                    if value == nil && !exposedBody.with({ $0 }) {
                        return export(spec, render: true, growth: nil, cancelled: stopped)
                    }
                    return .single(value)
                }
            } else {
                result = export(spec, render: spec.needsRender, growth: nil, cancelled: stopped)
            }
            let disposable = result.start(next: { result in
                let saved = result.map { file in
                    !stopped() && (deliver?(file) ?? (file.move(to: url) != nil))
                } ?? false
                if !saved { result?.discard() }
                subscriber.putNext(.completed(saved))
                subscriber.putCompletion()
            })
            return ActionDisposable {
                _ = cancelled.swap(true)
                disposable.dispose()
            }
        }
    }

    static func export(_ spec: EditVideoRenderSpec, render: Bool, growth: ((String, Int64, Int64) -> Void)? = nil, cancelled: @escaping () -> Bool = { false }) -> Signal<PlatformMovieFile?, NoError> {
        Signal { subscriber in
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("edited_video_\(UUID().uuidString).mp4")
            let finished = Atomic(value: false), answered = Atomic(value: false), work = DisposableSet()
            let isCancelled = { finished.with { $0 } || cancelled() }
            let finish: (PlatformMovieFile?) -> Void = { result in
                guard !answered.swap(true) else { return }
                guard !finished.swap(true) else {
                    result?.discard()
                    return
                }
                if result == nil { work.dispose() }
                subscriber.putNext(result)
                subscriber.putCompletion()
            }
            DispatchQueue(label: "org.telegram.editVideo.export", qos: .userInitiated).async {
                guard let media = Platform.current.mediaEditing,
                      let composition = media.trimmedVideo(url: spec.url, start: spec.trimStart, end: spec.trimEnd, includeAudio: !spec.isMuted, isCancelled: isCancelled),
                      !isCancelled() else { return finish(nil) }
                guard render else {
                    let operation = media.passthrough(composition, to: url) { finish($0.flatMap { PlatformMovieFile($0) }) }
                    return work.add(ActionDisposable(action: operation.cancel))
                }
                let display = composition.renderSize, size = EditVideoRenderer.outputSize(display: display, spec: spec)
                let quality = spec.quality ?? EditVideoQuality.bestAvailable(for: display)
                guard let rendered = EditVideoRenderer.videoComposition(for: .composition(composition), spec: spec, renderSize: size, isCancelled: isCancelled),
                      !isCancelled() else { return finish(nil) }
                guard let growth else {
                    let audio = PlatformAACEncoderConfiguration(outputSampleRate: 44100, outputChannels: quality.audioChannels, bitRate: quality.audioBitrate)
                    let operation = media.transcode(rendered, to: url, videoBitRate: quality.videoBitrate, audio: audio) { finish($0 ? PlatformMovieFile(url) : nil) }
                    return work.add(ActionDisposable(action: operation.cancel))
                }
                guard let reader = media.makeSampleReader(for: rendered, audioChannels: quality.audioChannels) else { return finish(nil) }
                work.add(ActionDisposable(action: reader.cancel))
                guard !isCancelled(), reader.start(), !reader.failed, !isCancelled() else { return finish(nil) }
                guard let width = Int(exactly: size.width), let height = Int(exactly: size.height),
                      let end = PlatformVideoTime(seconds: composition.duration, timescale: 90_000), end.ticks > 0 else { return finish(nil) }
                let movie = PlatformMovieFormat(width: width, height: height, look: .init(), soundRate: reader.hasAudio ? 44_100 : nil,
                                                videoKilobits: quality.videoBitrate / 1000, audioKilobits: quality.audioBitrate / 1000,
                                                soundChannels: quality.audioChannels, expectedSeconds: composition.duration, keyFrameInterval: 30)
                let encoders = PlatformMovieEncoders(picture: { MediaEncoders.h264($0, isCancelled: isCancelled) },
                                                     sound: { MediaEncoders.aac($0, isCancelled: isCancelled) }, sample: MediaEncodeSample.init)
                guard let writer = PortableMovieWriter(url, movie, encoders, frameRate: reader.frameRate, growth: { size, headerSize in
                    if !isCancelled() { growth(url.path, size, headerSize) }
                }) else { return finish(nil) }
                work.add(ActionDisposable(action: writer.cancel))
                guard writer.appendSamples(from: reader) else { return finish(nil) }
                writer.finish(at: end) { success in
                    reader.cancel()
                    finish(success ? writer.result : nil)
                }
            }
            return ActionDisposable {
                if !finished.swap(true) { work.dispose() }
            }
        }
    }
}
