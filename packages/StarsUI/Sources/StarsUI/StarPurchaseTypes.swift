import Postbox
import TelegramCore

public enum StarPurchaseType {

    public struct PaidMediaCount: Equatable {
        public let photoCount: Int
        public let videoCount: Int

        public init(photoCount: Int, videoCount: Int) {
            self.photoCount = photoCount
            self.videoCount = videoCount
        }
    }

    case bot
    case paidMedia(TelegramMediaImage, PaidMediaCount)
    case subscription(ExternalJoiningChatState.Invite)
    case botSubscription(TelegramMediaInvoice)
}

public enum StarPurchaseCompletionStatus : Equatable {
    case paid(messageId: MessageId?, peerId: PeerId?)
    case cancelled
    case failed

    public var rawValue: String {
        switch self {
        case .paid:
            return "paid"
        case .cancelled:
            return "cancelled"
        case .failed:
            return "failed"
        }
    }
}
