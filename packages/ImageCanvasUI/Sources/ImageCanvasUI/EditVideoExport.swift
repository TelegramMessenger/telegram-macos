import Foundation
import LoomApp; import LoomGeometry; import MediaDecodeXPC; import PlatformServices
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
    var maximumBytes: Int64?
    var maximumSide: CGFloat?

    var hasAdjustments: Bool {
        return tools.values.contains(where: { $0 != 0 }) || !tint.isDefault
    }

    var needsRender: Bool {
        return hasAdjustments || orientation != .up || crop != nil || overlay != nil || quality != nil || maximumBytes != nil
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
        let scale = min(1.0, min(quality.maxSide, spec.maximumSide ?? quality.maxSide) / max(cropped.width, cropped.height))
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

    static func enhancer(for source: PlatformMediaSource, at seconds: Double) -> PlatformPictureEnhancer? {
        guard let frame = Platform.current.mediaEditing?.frame(of: source, at: seconds, maximumSize: CGSize(width: 512, height: 512), tolerance: .infinity) else { return nil }
        return Platform.current.pictures.picture(frame).enhancer()
    }

    static func videoComposition(for source: PlatformMediaSource, spec: EditVideoRenderSpec, renderSize: CGSize, preview: Bool = false, progress: ((Double) -> Void)? = nil) -> PlatformVideoComposition? {
        guard let media = Platform.current.mediaEditing else { return nil }
        let enhance = (spec.tools[.enhance] ?? 0) > 0 ? enhancer(for: source, at: preview ? spec.trimStart : 0) : nil
        let fixedRate = !preview && (spec.hasAdjustments || spec.overlay != nil || spec.maximumBytes != nil)
        let composition = media.makePictureComposition(of: source, renderSize: renderSize, frameDuration: fixedRate ? (1, 30) : nil, renderer: renderer) { picture, time in
            progress?(time)
            return render(picture, spec: spec, enhance: enhance, outputSize: preview ? nil : renderSize)
        }
        if spec.maximumBytes != nil { composition.keepFrameDuration() }
        return composition
    }
}

func editImageCanvasBitRate(_ bitRate: Int, fitting maximumBytes: Int64?, seconds: Double) -> Int {
    guard let maximumBytes else { return bitRate }
    return Int(max(1000, min(Double(bitRate), Double(maximumBytes) * 8 * 0.9 / max(seconds, 0.001))))
}

func editImageCanvasLowerBitRate(_ bitRate: Int, of url: URL, fitting maximumBytes: Int64?) -> Int? {
    guard let maximumBytes, let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber, size.int64Value > maximumBytes else { return nil }
    return Int(max(1000, Double(bitRate) * Double(maximumBytes) / Double(size.int64Value) * 0.9))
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
            let exposedBody = Atomic<Bool>(value: false), isStreamed = useStreamingWriter && spec.needsRender
            let streamed = export(spec, to: url, growth: isStreamed ? { path, size, headerSize in
                if size > PendingVideoRenderEvent.minimumStreamingSize {
                    _ = exposedBody.swap(true)
                }
                subscriber.putNext(.progress(path: path, size: size, headerSize: headerSize))
            } : nil)
            return (streamed |> mapToSignal { saved -> Signal<Bool, NoError> in
                !saved && isStreamed && !exposedBody.with({ $0 }) ? export(spec, to: url) : .single(saved)
            }).start(next: { saved in
                subscriber.putNext(.completed(saved))
                subscriber.putCompletion()
            })
        }
    }

    static func export(_ spec: EditVideoRenderSpec, to destination: URL, growth: ((_ path: String, _ size: Int64, _ headerSize: Int64) -> Void)? = nil, progress: ((Float) -> Void)? = nil) -> Signal<Bool, NoError> {
        Signal { subscriber in
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("edited_video_\(UUID().uuidString).mp4")
            let finished = Atomic<Bool>(value: false), isCancelled = { finished.with { $0 } }, work = MetaDisposable()
            let finish: (Bool) -> Void = { saved in
                guard !finished.swap(true) else {
                    if saved { try? FileManager.default.removeItem(at: destination) }
                    return
                }
                subscriber.putNext(saved)
                subscriber.putCompletion()
            }
            let deliver: (URL?) -> Void = { result in
                let saved = !isCancelled() && result.map { (try? FileManager.default.moveItem(at: $0, to: destination)) != nil } ?? false
                if !saved { try? FileManager.default.removeItem(at: result ?? url) }
                finish(saved)
            }
            let queue = DispatchQueue(label: "org.telegram.editVideo.export")
            queue.async {
                guard !isCancelled(), spec.maximumBytes == nil || growth == nil, let media = Platform.current.mediaEditing, let composition = trimmedComposition(spec) else { return finish(false) }
                guard spec.needsRender else {
                    let copy = media.passthrough(composition, to: url, completion: deliver)
                    return work.set(ActionDisposable(action: copy.cancel))
                }
                let display = displaySize(media.inspect(url: spec.url)), size = EditVideoRenderer.outputSize(display: display, spec: spec)
                let quality = spec.quality ?? EditVideoQuality.bestAvailable(for: display)
                let report = progress.map { progress in { (time: Double) in
                    if !isCancelled(), composition.duration > 0 { progress(Float(min(1, max(0, time / composition.duration)))) }
                } }
                guard let rendered = EditVideoRenderer.videoComposition(for: .composition(composition), spec: spec, renderSize: size, progress: report) else { return finish(false) }
                guard let growth else {
                    let audio = PlatformAACEncoderConfiguration(outputSampleRate: 44100, outputChannels: quality.audioChannels, bitRate: quality.audioBitrate)
                    func write(_ bitRate: Int, attempts: Int) {
                        let whole = media.transcode(rendered, to: url, videoBitRate: bitRate, audio: audio) { saved in
                            guard saved, let lower = editImageCanvasLowerBitRate(bitRate, of: url, fitting: spec.maximumBytes) else { return deliver(saved ? url : nil) }
                            try? FileManager.default.removeItem(at: url)
                            guard attempts > 1 else { return deliver(nil) }
                            queue.async { isCancelled() ? deliver(nil) : write(lower, attempts: attempts - 1) }
                        }
                        work.set(ActionDisposable(action: whole.cancel))
                    }
                    return write(editImageCanvasBitRate(quality.videoBitrate, fitting: spec.maximumBytes, seconds: composition.duration), attempts: 3)
                }
                guard let reader = media.makeSampleReader(for: rendered, audioChannels: quality.audioChannels),
                      let end = PlatformVideoTime(seconds: composition.duration, timescale: 90000) else { return finish(false) }
                let format = PlatformMovieFormat(
                    width: Int(size.width), height: Int(size.height), look: .init(), soundRate: reader.hasAudio ? 44100 : nil,
                    videoKilobits: quality.videoBitrate / 1000, audioKilobits: quality.audioBitrate / 1000, soundChannels: quality.audioChannels,
                    expectedSeconds: composition.duration, keyFrameInterval: 30, cancellation: PlatformMovieCancellation(isCancelled)
                )
                let encoders = PlatformMovieEncoders(picture: MediaEncoders.h264, sound: MediaEncoders.aac, sample: MediaEncodeSample.init)
                guard let writer = PortableMovieWriter(url, format, encoders, frameRate: reader.frameRate, destination: destination, growth: { size, headerSize in
                    if !isCancelled() { growth(url.path, size, headerSize) }
                }), reader.start() else { return finish(false) }
                work.set(ActionDisposable {
                    reader.cancel()
                    DispatchQueue.global().async(execute: writer.cancel)
                })
                guard writer.append(from: reader) else {
                    reader.cancel()
                    writer.cancel()
                    return finish(false)
                }
                writer.finish(at: end) { saved in
                    work.dispose()
                    finish(saved)
                }
            }
            return ActionDisposable {
                if !finished.swap(true) { work.dispose() }
            }
        }
    }
}
