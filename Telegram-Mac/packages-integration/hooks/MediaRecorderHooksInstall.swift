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
    hooks.makeVideoCameraGLRenderer = { TGVideoCameraGLRenderer() }
    hooks.makeVideoCameraMovieRecorder = TGVideoCameraMovieRecorderBridge.init
    hooks.videoMessageAudioSettings = { bitrate in
        return TGMediaVideoConversionPresetSettings.audioSettings(for: TGMediaVideoConversionPresetVideoMessage, bitrate: bitrate)
    }
    hooks.videoMessageVideoSettings = { bitrate in
        let size = TGMediaVideoConversionPresetSettings.maximumSize(for: TGMediaVideoConversionPresetVideoMessage)
        return TGMediaVideoConversionPresetSettings.videoSettings(for: TGMediaVideoConversionPresetVideoMessage, dimensions: size, bitrate: bitrate)
    }
    hooks.saveBlurredThumbnail = { thumbnail, path in
        return thumbnail.blurred.saveToFile(path)
    }
    MediaRecorderHooks.install(hooks)
}
