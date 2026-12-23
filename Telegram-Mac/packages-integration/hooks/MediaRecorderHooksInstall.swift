import AVFoundation
import SwiftSignalKit
import MediaRecorder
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

private final class TGVideoCameraMovieRecorderBridge: NSObject, VideoCameraMovieRecorder, TGVideoCameraMovieRecorderDelegate {
    private var recorder: TGVideoCameraMovieRecorder!
    private weak var delegate: (any VideoCameraMovieRecorderDelegate)?

    init?(url: URL, delegate: any VideoCameraMovieRecorderDelegate, callbackQueue: DispatchQueue) {
        self.delegate = delegate
        super.init()
        guard let recorder = TGVideoCameraMovieRecorder(url: url, delegate: self, callbackQueue: callbackQueue) else {
            return nil
        }
        self.recorder = recorder
    }

    func addAudioTrack(withSourceFormatDescription formatDescription: CMFormatDescription?, settings: [AnyHashable: Any]?) {
        recorder.addAudioTrack(withSourceFormatDescription: formatDescription, settings: settings)
    }

    func addVideoTrack(withSourceFormatDescription formatDescription: CMFormatDescription?, transform: CGAffineTransform, settings: [AnyHashable: Any]?) {
        recorder.addVideoTrack(withSourceFormatDescription: formatDescription, transform: transform, settings: settings)
    }

    func prepareToRecord() {
        recorder.prepareToRecord()
    }

    func appendVideoPixelBuffer(_ pixelBuffer: CVPixelBuffer, withPresentationTime presentationTime: CMTime) {
        recorder.appendVideoPixelBuffer(pixelBuffer, withPresentationTime: presentationTime)
    }

    func appendAudioSampleBuffer(_ sampleBuffer: CMSampleBuffer) {
        recorder.appendAudioSampleBuffer(sampleBuffer)
    }

    func finishRecording() {
        recorder.finishRecording()
    }

    func videoDuration() -> TimeInterval {
        return recorder.videoDuration()
    }

    func movieRecorderDidFinishPreparing(_ recorder: TGVideoCameraMovieRecorder!) {
        delegate?.movieRecorderDidFinishPreparing(self)
    }

    func movieRecorder(_ recorder: TGVideoCameraMovieRecorder!, didFailWithError error: Error!) {
        delegate?.movieRecorder(self, didFailWithError: error)
    }

    func movieRecorderDidFinishRecording(_ recorder: TGVideoCameraMovieRecorder!) {
        delegate?.movieRecorderDidFinishRecording(self)
    }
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
    hooks.makeVideoCameraMovieRecorder = TGVideoCameraMovieRecorderBridge.init
    hooks.videoMessageAudioSettings = { bitrate in
        return TGMediaVideoConversionPresetSettings.audioSettings(for: TGMediaVideoConversionPresetVideoMessage, bitrate: bitrate)
    }
    hooks.videoMessageVideoSettings = { bitrate in
        let size = TGMediaVideoConversionPresetSettings.maximumSize(for: TGMediaVideoConversionPresetVideoMessage)
        return TGMediaVideoConversionPresetSettings.videoSettings(for: TGMediaVideoConversionPresetVideoMessage, dimensions: size, bitrate: bitrate)
    }
    MediaRecorderHooks.install(hooks)
}
