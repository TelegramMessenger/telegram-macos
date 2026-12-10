import IdentifiedEquatable
import Postbox
import TelegramCore

public enum StarPurchaseType : ValueEquatable {

    public struct PaidMediaCount: Equatable {
        public let photoCount: Int
        public let videoCount: Int

        public var total: Int {
            return photoCount + videoCount
        }
        public init(photoCount: Int, videoCount: Int) {
            self.photoCount = photoCount
            self.videoCount = videoCount
        }
    }

    case bot
    case paidMedia(TelegramMediaImage, PaidMediaCount)
    case subscription(ExternalJoiningChatState.Invite)
    case botSubscription(TelegramMediaInvoice)

    public func isValueEqual(to other: StarPurchaseType) -> Bool {
        switch (self, other) {
        case (.bot, .bot):
            return true
        case let (.paidMedia(lhsImage, lhsCount), .paidMedia(rhsImage, rhsCount)):
            return lhsImage.isEqual(to: rhsImage) && lhsCount == rhsCount
        case let (.subscription(lhsInvite), .subscription(rhsInvite)):
            return lhsInvite == rhsInvite
        case let (.botSubscription(lhsInvoice), .botSubscription(rhsInvoice)):
            return lhsInvoice.id == rhsInvoice.id
        default:
            return false
        }
    }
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
