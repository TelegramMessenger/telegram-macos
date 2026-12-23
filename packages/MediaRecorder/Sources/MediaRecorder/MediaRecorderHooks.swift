import Foundation
import AppAnalytics
import SwiftSignalKit
import ChatModeTypes

public struct MediaRecorderHooks {
    public var makeVideoAsset: ((URL) -> (any VideoRecorderAsset)?)?
    public var makeVideoComposition: (([any VideoRecorderAsset]) -> (any VideoRecorderAsset)?)?
    public var makeVideoExporter: ((any VideoRecorderAsset) -> (any VideoRecorderExporter)?)?
    public var makeVideoCameraGLRenderer: (() -> any VideoCameraGLRenderer)?
    public var makeVideoCameraMovieRecorder: ((URL, any VideoCameraMovieRecorderDelegate, DispatchQueue) -> (any VideoCameraMovieRecorder)?)?
    public var videoMessageAudioSettings: ((Int32) -> [AnyHashable: Any]?)?
    public var videoMessageVideoSettings: ((Int32) -> [AnyHashable: Any]?)?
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
