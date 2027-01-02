import TelegramCore

public enum StarPurchaseType {
    case bot
    case subscription(ExternalJoiningChatState.Invite)
    case botSubscription(TelegramMediaInvoice)
}

public enum StarPurchaseCompletionStatus : Equatable {
    case paid(messageId: EngineMessage.Id?, peerId: EnginePeer.Id?)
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
