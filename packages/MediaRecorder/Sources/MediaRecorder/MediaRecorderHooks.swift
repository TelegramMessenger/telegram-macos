import Cocoa
import AVFoundation
import AppAnalytics
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import MediaSenderTypes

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
    func movieRecorder(_ recorder: any VideoCameraMovieRecorder, didFailWithError error: Error?)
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

public struct MediaRecorderHooks {
    public var setPendingRecording: ((Any, Signal<[MediaSenderContainer], NoError>, AnalyticsContext, AnalyticsRecordingRequest?) -> Void)?
    public var setPendingMediaWithContext: ((Any, Signal<[MediaSenderContainer], NoError>, AnalyticsContext) -> Void)?
    public var makeVideoCameraGLRenderer: (() -> any VideoCameraGLRenderer)?
    public var makeVideoCameraMovieRecorder: ((URL, any VideoCameraMovieRecorderDelegate, DispatchQueue) -> (any VideoCameraMovieRecorder)?)?
    public var videoMessageAudioSettings: ((Int32) -> [AnyHashable: Any]?)?
    public var videoMessageVideoSettings: ((Int32) -> [AnyHashable: Any]?)?
    public var saveBlurredThumbnail: ((CGImage, String) -> Bool)?
    public let setPendingMedia: (Any, Signal<[MediaSenderContainer], NoError>) -> Void
    public let clearRecordingState: (Any) -> Void

    public init(setPendingMedia: @escaping (Any, Signal<[MediaSenderContainer], NoError>) -> Void,
                clearRecordingState: @escaping (Any) -> Void) {
        self.setPendingMedia = setPendingMedia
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

public func installMediaRecorderHooks(_ hooks: MediaRecorderHooks) {
    MediaRecorderHooks.install(hooks)
}
