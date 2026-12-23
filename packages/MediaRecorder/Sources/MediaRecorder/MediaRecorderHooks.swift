import Foundation
import AVFoundation
import AppAnalytics
import SwiftSignalKit
import ChatModeTypes

public protocol VideoCameraGLRenderer: AnyObject {
    var outputFormatDescription: CMFormatDescription? { get }
    var orientation: AVCaptureVideoOrientation { get set }
    var mirror: Bool { get set }
    var decorationFrame: Int { get set }
    func setDecorationWatermark(_ watermark: CGImage, planeFrames: CGImage, planeFrameCount: Int)
    func prepareForInput(with inputFormatDescription: CMFormatDescription, outputRetainedBufferCountHint: Int) -> Bool
    func renderPixelBuffer(_ pixelBuffer: CVPixelBuffer) -> CVPixelBuffer?
}

public protocol VideoCameraMovieRecorderDelegate: AnyObject {
    func movieRecorderDidFinishPreparing(_ recorder: any VideoCameraMovieRecorder)
    func movieRecorder(_ recorder: any VideoCameraMovieRecorder, didFailWithError _: Error?)
    func movieRecorderDidFinishRecording(_ recorder: any VideoCameraMovieRecorder)
}

public protocol VideoCameraMovieRecorder: AnyObject {
    func addAudioTrack(withSourceFormatDescription formatDescription: CMFormatDescription?, settings: [AnyHashable: Any]?)
    func addVideoTrack(withSourceFormatDescription formatDescription: CMFormatDescription?, transform: CGAffineTransform, settings: [AnyHashable: Any]?)
    func prepareToRecord()
    func appendVideoPixelBuffer(_ pixelBuffer: CVPixelBuffer, withPresentationTime presentationTime: CMTime)
    func appendAudioSampleBuffer(_ sampleBuffer: CMSampleBuffer)
    func finishRecording()
    func videoDuration() -> TimeInterval
}

extension AVAsset: VideoRecorderAsset {
    public var durationSeconds: Double { duration.seconds }
    public var hasVideoTrack: Bool {
        guard let video = tracks(withMediaType: .video).first else { return false }
        return video.timeRange.isValid && !video.timeRange.isEmpty && video.timeRange.start.isNumeric && video.timeRange.duration.isNumeric && video.timeRange.duration.seconds > 0
    }
}

public struct MediaRecorderHooks {
    public var makeVideoAsset: ((URL) -> (any VideoRecorderAsset)?)?
    public var makeVideoComposition: (([any VideoRecorderAsset]) -> (any VideoRecorderAsset)?)?
    public var makeVideoExporter: ((any VideoRecorderAsset) -> (any VideoRecorderExporter)?)?
    public var makeVideoCameraGLRenderer: (() -> any VideoCameraGLRenderer)?
    public var makeVideoCameraMovieRecorder: ((URL, any VideoCameraMovieRecorderDelegate, DispatchQueue) -> (any VideoCameraMovieRecorder)?)?
    public var videoMessageAudioSettings: ((Int32) -> [AnyHashable: Any]?)?
    public var videoMessageVideoSettings: ((Int32) -> [AnyHashable: Any]?)?
    public var saveBlurredThumbnail: ((CGImage, String) -> Bool)?
    public let setPendingRecording: (Any, Signal<[MediaSenderContainer], NoError>, AnalyticsContext, AnalyticsRecordingRequest?) -> Void
    public let clearRecordingState: (Any) -> Void

    public init(setPendingRecording: @escaping (Any, Signal<[MediaSenderContainer], NoError>, AnalyticsContext, AnalyticsRecordingRequest?) -> Void,
                clearRecordingState: @escaping (Any) -> Void) {
        self.setPendingRecording = setPendingRecording
        self.clearRecordingState = clearRecordingState
    }

    private static var value: MediaRecorderHooks?

    public static var shared: MediaRecorderHooks {
        guard let value = value else {
            preconditionFailure("MediaRecorderHooks not installed")
        }
        return value
    }

    public static func install(_ hooks: MediaRecorderHooks) {
        self.value = hooks
    }
}
