import Foundation
import AppAnalytics
import SwiftSignalKit
import ChatModeTypes
import TelegramContext

public enum MediaRecorderHooks {
    public static var setPendingRecording: (Any, Signal<[MediaSenderContainer], NoError>, AnalyticsContext, AnalyticsRecordingRequest?) -> Void = { _, _, _, request in request?.end() }
    public static var clearRecordingState: (Any) -> Void = { _ in }
    public static var recordingNotStored: (any AccountContextProtocol, _ sentDuration: Double?) -> Void = { _, _ in }
    public static var videoNotStored: (any AccountContextProtocol, _ duration: Double?, _ isSent: Bool) -> Void = { _, _, _ in }
}
