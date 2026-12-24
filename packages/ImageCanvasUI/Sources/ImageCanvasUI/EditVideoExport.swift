import Foundation
import AVFoundation; import LoomCore; import PlatformServices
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
    var overlay: CGImage?
    var overlayAtTime: ((Double) -> CGImage?)?
    var quality: EditVideoQuality?

    init(url: URL, trimStart: Double, trimEnd: Double, isMuted: Bool, tools: [EditVideoTool: Int] = [:], tint: EditVideoTint = EditVideoTint(), orientation: EditVideoOrientation = .up, crop: CGRect? = nil, overlay: CGImage? = nil, quality: EditVideoQuality? = nil, overlayAtTime: ((Double) -> CGImage?)? = nil) {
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

    static func picture(_ image: CGImage) -> PlatformPicture { Platform.current.pictures.picture(PlatformImage(image)) }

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
        let moved = image.transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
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
            let scaled = overlayImage.transformed(by: CGAffineTransform(scaleX: extent.width / overlayImage.extent.width, y: extent.height / overlayImage.extent.height).concatenating(CGAffineTransform(translationX: extent.minX, y: extent.minY)))
            image = scaled.composited(over: image).cropped(to: extent)
        }
        image = orient(image, spec.orientation)
        let oriented = image.extent.size
        let rect = cropRect(spec.crop, in: oriented)
        image = image.cropped(to: rect).transformed(by: CGAffineTransform(translationX: -rect.minX, y: -rect.minY))
        if let outputSize = outputSize, rect.width > 0, rect.height > 0 {
            image = image.transformed(by: CGAffineTransform(scaleX: outputSize.width / rect.width, y: outputSize.height / rect.height))
            image = image.cropped(to: CGRect(origin: .zero, size: outputSize))
        }
        return image
    }

    static func enhancer(for asset: AVAsset, at seconds: Double) -> PlatformPictureEnhancer? {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 512, height: 512)
        guard let frame = try? generator.copyCGImage(at: CMTime(seconds: seconds, preferredTimescale: 600), actualTime: nil) else {
            return nil
        }
        return picture(frame).enhancer()
    }

    static func videoComposition(for asset: AVAsset, spec: EditVideoRenderSpec, outputSize: CGSize?, enhanceAt seconds: Double = 0) -> AVMutableVideoComposition {
        let enhance = (spec.tools[.enhance] ?? 0) > 0 ? enhancer(for: asset, at: seconds) : nil
        let composition = AVMutableVideoComposition.pictures(of: asset, renderer: renderer) {
            render($0, spec: spec, enhance: enhance, outputSize: outputSize, time: $1.seconds)
        }
        let display = composition.renderSize
        composition.renderSize = outputSize ?? croppedSize(display: display, spec: spec)
        if outputSize != nil, spec.hasAdjustments || spec.overlay != nil || spec.overlayAtTime != nil {
            composition.frameDuration = CMTime(value: 1, timescale: 30)
        }
        return composition
    }
}

enum EditVideoExport {
    static let minimumTrimDuration: Double = 1.0
    static let minimumTrimmableDuration: Double = 1.5
    static let epsilon: Double = 0.01

    static func displaySize(of url: URL) -> CGSize {
        guard let track = AVURLAsset(url: url).tracks(withMediaType: .video).first else {
            return CGSize(width: 16, height: 9)
        }
        let size = track.naturalSize.applying(track.preferredTransform)
        return CGSize(width: abs(size.width), height: abs(size.height))
    }

    static func preferredAudioTrack(in asset: AVAsset) -> AVAssetTrack? {
        let tracks = asset.tracks(withMediaType: .audio)
        return tracks.first(where: { track in
            guard let description = track.formatDescriptions.first else { return false }
            return CMFormatDescriptionGetMediaSubType(description as! CMFormatDescription) == kAudioFormatMPEG4AAC
        }) ?? tracks.first
    }

    static func linearPCMAudioSettings(channelCount: Int) -> [String: Any] {
        var layout = AudioChannelLayout()
        layout.mChannelLayoutTag = channelCount == 1 ? kAudioChannelLayoutTag_Mono : kAudioChannelLayoutTag_Stereo
        return [AVFormatIDKey: kAudioFormatLinearPCM, AVNumberOfChannelsKey: channelCount,
                AVChannelLayoutKey: Data(bytes: &layout, count: MemoryLayout<AudioChannelLayout>.size)]
    }

    static func trimmedComposition(_ spec: EditVideoRenderSpec) -> AVMutableComposition? {
        let asset = AVURLAsset(url: spec.url)
        let duration = asset.duration
        guard let videoTrack = asset.tracks(withMediaType: .video).first, duration.seconds > 0 else {
            return nil
        }
        let start = CMTime(seconds: max(0, spec.trimStart), preferredTimescale: 600)
        let end = CMTimeMinimum(CMTime(seconds: spec.trimEnd, preferredTimescale: 600), duration)
        guard end > start else {
            return nil
        }
        let range = CMTimeRange(start: start, end: end)
        let composition = AVMutableComposition()
        do {
            guard let compositionVideo = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
                return nil
            }
            try compositionVideo.insertTimeRange(range, of: videoTrack, at: .zero)
            compositionVideo.preferredTransform = videoTrack.preferredTransform
            if !spec.isMuted, let audioTrack = preferredAudioTrack(in: asset), case let audioRange = range.intersection(audioTrack.timeRange), !audioRange.isEmpty,
               let compositionAudio = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
                try compositionAudio.insertTimeRange(audioRange, of: audioTrack, at: audioRange.start - range.start)
            }
        } catch {
            return nil
        }
        return composition
    }

    static func outputDimensions(_ spec: EditVideoRenderSpec, display: CGSize) -> CGSize {
        if spec.needsRender {
            return EditVideoRenderer.outputSize(display: display, spec: spec)
        }
        return CGSize(width: floor(display.width), height: floor(display.height))
    }

    static func still(_ asset: AVAsset, at seconds: Double) -> CGImage? {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        generator.maximumSize = CGSize(width: 1920, height: 1920)
        return try? generator.copyCGImage(at: CMTime(seconds: seconds, preferredTimescale: 600), actualTime: nil)
    }

    static func frame(_ spec: EditVideoRenderSpec, maxSide: CGFloat) -> CGImage? {
        let asset = AVURLAsset(url: spec.url)
        guard let still = still(asset, at: spec.trimStart) else {
            return nil
        }
        let enhance = (spec.tools[.enhance] ?? 0) > 0 ? EditVideoRenderer.enhancer(for: asset, at: spec.trimStart) : nil
        var image = EditVideoRenderer.render(EditVideoRenderer.picture(still), spec: spec, enhance: enhance, outputSize: nil)
        let size = image.extent.size
        guard size.width > 0, size.height > 0 else {
            return nil
        }
        let scale = min(1.0, maxSide / max(size.width, size.height))
        let target = CGSize(width: max(1, floor(size.width * scale)), height: max(1, floor(size.height * scale)))
        image = image.transformed(by: CGAffineTransform(scaleX: target.width / size.width, y: target.height / size.height))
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
            guard let composition = trimmedComposition(spec), let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough) else {
                subscriber.putNext(nil)
                subscriber.putCompletion()
                return EmptyDisposable
            }
            let fileType: AVFileType = session.supportedFileTypes.contains(.mp4) ? .mp4 : .mov
            let path = NSTemporaryDirectory() + "edited_video_\(Int64.random(in: 0 ... Int64.max))." + (fileType == .mp4 ? "mp4" : "mov")
            session.outputURL = URL(fileURLWithPath: path)
            session.outputFileType = fileType
            session.shouldOptimizeForNetworkUse = true
            session.exportAsynchronously {
                if session.status == .completed {
                    subscriber.putNext(URL(fileURLWithPath: path))
                } else {
                    try? FileManager.default.removeItem(atPath: path)
                    subscriber.putNext(nil)
                }
                subscriber.putCompletion()
            }
            return ActionDisposable {
                if session.status == .waiting || session.status == .exporting {
                    session.cancelExport()
                }
            }
        } |> runOn(.concurrentDefaultQueue())
    }

    private struct ReencodeFormat {
        let spec: EditVideoRenderSpec
        let outputSize: CGSize
        let quality: EditVideoQuality

        init(_ spec: EditVideoRenderSpec) {
            let display = displaySize(of: spec.url)
            self.spec = spec
            outputSize = EditVideoRenderer.outputSize(display: display, spec: spec)
            quality = spec.quality ?? EditVideoQuality.bestAvailable(for: display)
        }

        func videoOutput(for composition: AVMutableComposition) -> AVAssetReaderVideoCompositionOutput {
            let rendered = EditVideoRenderer.videoComposition(for: composition, spec: spec, outputSize: outputSize)
            let output = AVAssetReaderVideoCompositionOutput(videoTracks: composition.tracks(withMediaType: .video),
                videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
            output.videoComposition = rendered
            output.alwaysCopiesSampleData = false
            return output
        }

        func audioOutput(for composition: AVMutableComposition) -> AVAssetReaderAudioMixOutput? {
            let tracks = composition.tracks(withMediaType: .audio)
            guard !spec.isMuted, !tracks.isEmpty else { return nil }
            return AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: linearPCMAudioSettings(channelCount: quality.audioChannels))
        }

        var videoSettings: [String: Any] {
            [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: Int(outputSize.width),
                AVVideoHeightKey: Int(outputSize.height),
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: quality.videoBitrate,
                    AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                    AVVideoH264EntropyModeKey: AVVideoH264EntropyModeCABAC
                ]
            ]
        }

        var audioSettings: [String: Any] {
            [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100,
             AVNumberOfChannelsKey: quality.audioChannels, AVEncoderBitRateKey: quality.audioBitrate]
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
            guard let composition = trimmedComposition(spec), let reader = try? AVAssetReader(asset: composition) else {
                fail()
                return EmptyDisposable
            }
            let format = ReencodeFormat(spec)
            let videoOutput = format.videoOutput(for: composition)
            guard reader.canAdd(videoOutput) else { fail(); return EmptyDisposable }
            reader.add(videoOutput)
            let audioOutput = format.audioOutput(for: composition)
            if let audioOutput {
                guard reader.canAdd(audioOutput) else { fail(); return EmptyDisposable }
                reader.add(audioOutput)
            }
            let sourceRate = composition.tracks(withMediaType: .video).first?.nominalFrameRate ?? 30
            let configuration = EditVideoStreamingConfiguration(
                videoBitRate: format.quality.videoBitrate, audioBitRate: format.quality.audioBitrate, audioChannels: format.quality.audioChannels,
                dimensions: format.outputSize, frameRate: Double(sourceRate)
            )
            let writer = EditVideoStreamingWriter(expectedDuration: composition.duration.seconds)
            writer.setup(configuration: configuration, outputPath: url.path)
            writer.setupVideoInput(configuration: configuration)
            if audioOutput != nil { writer.enableAudio() }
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
            let remaining = Atomic<Int>(value: audioOutput == nil ? 1 : 2)
            let finish: () -> Void = {
                guard !stopped.with({ $0 }), reader.status != .failed, reader.status != .cancelled else {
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
                _ output: AVAssetReaderOutput,
                ready: () -> Bool,
                append: (CMSampleBuffer) -> Bool,
                markFinished: () -> Void
            ) {
                while ready() {
                    guard !stopped.with({ $0 }), reader.status == .reading, let buffer = output.copyNextSampleBuffer() else {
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
                drain(videoOutput, ready: { writer.isReadyForMoreVideoData }, append: writer.appendVideoBuffer,
                      markFinished: writer.markVideoAsFinished)
            }
            if let audioOutput {
                writer.requestAudioDataWhenReady(on: queue) {
                    drain(audioOutput, ready: { writer.isReadyForMoreAudioData }, append: writer.appendAudioBuffer,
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
            let fail: () -> Void = {
                try? FileManager.default.removeItem(at: url)
                subscriber.putNext(nil)
                subscriber.putCompletion()
            }
            guard let composition = trimmedComposition(spec), let reader = try? AVAssetReader(asset: composition), let writer = try? AVAssetWriter(outputURL: url, fileType: .mp4) else {
                fail()
                return EmptyDisposable
            }
            let format = ReencodeFormat(spec)
            let videoOutput = format.videoOutput(for: composition)
            guard reader.canAdd(videoOutput) else {
                fail()
                return EmptyDisposable
            }
            reader.add(videoOutput)

            let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: format.videoSettings)
            videoInput.expectsMediaDataInRealTime = false
            guard writer.canAdd(videoInput) else {
                fail()
                return EmptyDisposable
            }
            writer.add(videoInput)

            var pairs: [(AVAssetReaderOutput, AVAssetWriterInput, String)] = [(videoOutput, videoInput, "video")]
            if let output = format.audioOutput(for: composition) {
                let input = AVAssetWriterInput(mediaType: .audio, outputSettings: format.audioSettings)
                input.expectsMediaDataInRealTime = false
                if reader.canAdd(output), writer.canAdd(input) {
                    reader.add(output)
                    writer.add(input)
                    pairs.append((output, input, "audio"))
                }
            }

            writer.shouldOptimizeForNetworkUse = true
            guard reader.startReading(), writer.startWriting() else {
                fail()
                return EmptyDisposable
            }
            writer.startSession(atSourceTime: .zero)

            let remaining = Atomic<Int>(value: pairs.count)
            let stopped = Atomic<Bool>(value: false)
            let finish: () -> Void = {
                if stopped.with({ $0 }) || reader.status == .failed || reader.status == .cancelled {
                    if reader.status == .reading {
                        reader.cancelReading()
                    }
                    if writer.status == .writing {
                        writer.cancelWriting()
                    }
                    fail()
                    return
                }
                writer.finishWriting {
                    if writer.status == .completed {
                        subscriber.putNext(url)
                        subscriber.putCompletion()
                    } else {
                        fail()
                    }
                }
            }
            for (output, input, label) in pairs {
                let queue = DispatchQueue(label: "org.telegram.editVideo.\(label)")
                input.requestMediaDataWhenReady(on: queue) {
                    while input.isReadyForMoreMediaData {
                        var done = false
                        if !stopped.with({ $0 }), reader.status == .reading, let buffer = output.copyNextSampleBuffer() {
                            if !input.append(buffer) {
                                _ = stopped.swap(true)
                                done = true
                            }
                        } else {
                            done = true
                        }
                        if done {
                            input.markAsFinished()
                            if remaining.modify({ $0 - 1 }) == 0 {
                                finish()
                            }
                            return
                        }
                    }
                }
            }
            return ActionDisposable {
                _ = stopped.swap(true)
            }
        } |> runOn(.concurrentDefaultQueue())
    }
}
