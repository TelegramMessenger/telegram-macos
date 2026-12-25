import Foundation
import AppAnalytics
import SwiftSignalKit
import ChatModeTypes
import TelegramContext

public struct MediaRecorderHooks {
    public let setPendingRecording: (Any, Signal<[MediaSenderContainer], NoError>, AnalyticsContext, AnalyticsRecordingRequest?) -> Void
    public let clearRecordingState: (Any) -> Void
    public let recordingNotStored: (any AccountContextProtocol, _ sentDuration: Double?) -> Void
    public let videoNotStored: (any AccountContextProtocol, _ duration: Double?, _ isSent: Bool) -> Void

    public init(setPendingRecording: @escaping (Any, Signal<[MediaSenderContainer], NoError>, AnalyticsContext, AnalyticsRecordingRequest?) -> Void,
                clearRecordingState: @escaping (Any) -> Void, recordingNotStored: @escaping (any AccountContextProtocol, Double?) -> Void = { _, _ in },
                videoNotStored: @escaping (any AccountContextProtocol, Double?, Bool) -> Void = { _, _, _ in }) {
        self.setPendingRecording = setPendingRecording
        self.clearRecordingState = clearRecordingState
        self.recordingNotStored = recordingNotStored
        self.videoNotStored = videoNotStored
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
