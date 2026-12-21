import AppAnalytics
import TelegramContext
import ChatModeTypes
import InputDataUI

public struct VideoRecorderPresentationHooks {
    public typealias Present = (
        any AccountContextProtocol,
        ChatRecordingVideoState,
        @escaping ([MediaSenderContainer]) -> Void,
        (([MediaSenderContainer], AnalyticsRecordingRequest?) -> Void)?,
        @escaping () -> Void
    ) -> LoomScreenModal?

    public let present: Present
    public let closeModal: () -> Void
    public let currentModal: () -> LoomScreenModal?

    public init(present: @escaping Present, closeModal: @escaping () -> Void, currentModal: @escaping () -> LoomScreenModal?) {
        self.present = present
        self.closeModal = closeModal
        self.currentModal = currentModal
    }

    public static var shared = VideoRecorderPresentationHooks(
        present: { _, _, _, _, _ in nil },
        closeModal: {},
        currentModal: { nil }
    )
}
