import AppKit
import AppAnalytics
import TelegramContext
import MediaSenderTypes
import TGUIKit

public protocol VideoRecorderPreviewProviding: AnyObject {
    var previewView: NSView? { get }
}

public struct VideoRecorderPresentationHooks {
    public typealias MakeModal = (
        any AccountContextProtocol,
        ChatRecordingVideoState,
        @escaping ([MediaSenderContainer]) -> Void,
        (([MediaSenderContainer], AnalyticsRecordingRequest?) -> Void)?,
        @escaping () -> Void
    ) -> (ModalViewController & VideoRecorderPreviewProviding)?

    public let makeModal: MakeModal
    public let closeModal: () -> Void
    public let isMouseInsideModal: () -> Bool

    public init(makeModal: @escaping MakeModal, closeModal: @escaping () -> Void, isMouseInsideModal: @escaping () -> Bool) {
        self.makeModal = makeModal
        self.closeModal = closeModal
        self.isMouseInsideModal = isMouseInsideModal
    }

    public static var shared = VideoRecorderPresentationHooks(
        makeModal: { _, _, _, _, _ in nil },
        closeModal: {},
        isMouseInsideModal: { false }
    )
}
