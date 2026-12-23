import AVFoundation
import SwiftSignalKit
import MediaRecorder
import PlatformServices
import TelegramMedia
import ChatUI

extension TGVideoCameraGLRenderer: @retroactive VideoCameraGLRenderer {}

public extension VideoCameraGLRenderer where Self: TGVideoCameraGLRenderer {
    var outputFormatDescription: CMFormatDescription? { (self as TGVideoCameraGLRenderer).outputFormatDescription }

    func setDecorationWatermark(_ watermark: CGImage, planeFrames: CGImage, planeFrameCount: Int) {
        setDecorationWatermark(Optional(watermark), planeFrames: planeFrames, planeFrameCount: planeFrameCount)
    }

    func prepareForInput(with inputFormatDescription: CMFormatDescription, outputRetainedBufferCountHint: Int) -> Bool {
        prepareForInput(with: Optional(inputFormatDescription), outputRetainedBufferCountHint: outputRetainedBufferCountHint)
    }

    func renderPixelBuffer(_ pixelBuffer: CVPixelBuffer) -> CVPixelBuffer? {
        return copyRenderedPixelBuffer(pixelBuffer)?.takeRetainedValue()
    }
}

private final class VideoMessageRecorder: VideoCameraMovieRecorder {
    private var writer: PlatformVideoMessageWriter!
    private var audioFormat: CMFormatDescription?
    private var audioSettings: [String: Any]?
    private var videoFormat: CMFormatDescription?
    private var transform = CGAffineTransform.identity
    private var videoSettings: [String: Any]?

    init?(url: URL, delegate: any VideoCameraMovieRecorderDelegate, callbackQueue: DispatchQueue) {
        guard let movies = Platform.current.videoMessageMovies else { return nil }
        writer = movies.writer(url: url, callbackQueue: callbackQueue) { [weak self, weak delegate] event in
            guard let self, let delegate else { return }
            switch event {
            case .prepared: delegate.movieRecorderDidFinishPreparing(self)
            case .finished: delegate.movieRecorderDidFinishRecording(self)
            case let .failed(error): delegate.movieRecorder(self, didFailWithError: error)
            }
        }
    }

    func addAudioTrack(withSourceFormatDescription formatDescription: CMFormatDescription?, settings: [AnyHashable: Any]?) {
        audioFormat = formatDescription
        audioSettings = settings as? [String: Any]
    }

    func addVideoTrack(withSourceFormatDescription formatDescription: CMFormatDescription?, transform: CGAffineTransform, settings: [AnyHashable: Any]?) {
        videoFormat = formatDescription
        self.transform = transform
        videoSettings = settings as? [String: Any]
    }

    func prepareToRecord() {
        writer.prepare(videoFormat: videoFormat, transform: transform, videoSettings: videoSettings, audioFormat: audioFormat, audioSettings: audioSettings)
    }

    func appendVideoPixelBuffer(_ pixelBuffer: CVPixelBuffer, withPresentationTime presentationTime: CMTime) {
        writer.append(pixelBuffer: pixelBuffer, presentationTime: presentationTime)
    }

    func appendAudioSampleBuffer(_ sampleBuffer: CMSampleBuffer) { writer.append(audio: sampleBuffer) }
    func finishRecording() { writer.finish() }
    func videoDuration() -> TimeInterval { writer.duration }
}

private final class TGVideoRecorderExporter: VideoRecorderExporter {
    private let asset: AVAsset
    private var session: AVAssetExportSession?

    init(asset: AVAsset) {
        self.asset = asset
    }

    func start(outputPath: String, trimRange: Range<Double>?, completion: @escaping (Bool) -> Void) {
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough), session.supportedFileTypes.contains(.mp4) else {
            completion(false)
            return
        }
        self.session = session
        session.outputURL = URL(fileURLWithPath: outputPath)
        session.outputFileType = .mp4
        session.shouldOptimizeForNetworkUse = true
        if let trimRange {
            let scale = max(60000, asset.duration.timescale)
            let start = CMTime(seconds: trimRange.lowerBound, preferredTimescale: scale)
            let end = min(CMTime(seconds: trimRange.upperBound, preferredTimescale: scale), asset.duration)
            guard start.isNumeric, end.isNumeric, end > start else {
                completion(false)
                return
            }
            session.timeRange = CMTimeRange(start: start, end: end)
        }
        session.exportAsynchronously { [weak self] in
            completion(self?.session?.status == .completed && self?.session?.error == nil)
        }
    }

    func cancel() {
        session?.cancelExport()
    }
}

extension AVAsset: @retroactive VideoRecorderAsset {
    public var durationSeconds: Double { duration.seconds }
    public var hasVideoTrack: Bool {
        guard let video = tracks(withMediaType: .video).first else { return false }
        return video.timeRange.isValid && !video.timeRange.isEmpty && video.timeRange.start.isNumeric && video.timeRange.duration.isNumeric && video.timeRange.duration.seconds > 0
    }
}

private func makeVideoComposition(_ assets: [any VideoRecorderAsset]) -> (any VideoRecorderAsset)? {
    let composition = AVMutableComposition()
    for source in assets {
        guard let asset = source as? AVAsset, let video = asset.tracks(withMediaType: .video).first else { return nil }
        do {
            try composition.insertTimeRange(video.timeRange, of: asset, at: composition.duration)
        } catch {
            return nil
        }
    }
    return composition
}

private func makeVideoExporter(_ asset: any VideoRecorderAsset) -> (any VideoRecorderExporter)? {
    guard let asset = asset as? AVAsset else { return nil }
    return TGVideoRecorderExporter(asset: asset)
}

func installMediaRecorderUIHooks() {
    var hooks = MediaRecorderHooks(setPendingRecording: { chatInteraction, data, analyticsContext, request in
        guard let chatInteraction = chatInteraction as? ChatInteraction else {
            request?.end()
            return
        }
        chatInteraction.recordingSubmissionPromise.set(data |> map { ($0, analyticsContext, request) })
    }, clearRecordingState: { chatInteraction in
        (chatInteraction as? ChatInteraction)?.update { $0.withoutRecordingState() }
    })
    hooks.makeVideoAsset = { AVURLAsset(url: $0) }
    hooks.makeVideoComposition = makeVideoComposition
    hooks.makeVideoExporter = makeVideoExporter
    hooks.makeVideoCameraGLRenderer = {
        let renderer = TGVideoCameraGLRenderer()
        renderer.orientation = .portrait
        renderer.mirror = true
        return renderer
    }
    hooks.makeVideoCameraMovieRecorder = VideoMessageRecorder.init
    hooks.videoMessageAudioSettings = { Platform.current.videoMessageMovies?.audioSettings(bitrate: $0) }
    hooks.videoMessageVideoSettings = { Platform.current.videoMessageMovies?.videoSettings(bitrate: $0) }
    MediaRecorderHooks.install(hooks)
}
