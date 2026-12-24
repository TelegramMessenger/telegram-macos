import TelegramCore
import Postbox

public func makeThreadIdMessageId(peerId: PeerId, threadId: Int64) -> MessageId {
    let messageId = MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: Int32(clamping: threadId))
    return messageId
}

public func makeThreadReplySubject(peerId: PeerId, threadId: Int64?, isMonoforum: Bool) -> EngineMessageReplySubject? {
    guard let threadId, !isMonoforum, threadId != Message.newTopicThreadId else {
        return nil
    }
    return EngineMessageReplySubject(messageId: makeThreadIdMessageId(peerId: peerId, threadId: threadId), quote: nil, innerSubject: nil)
}

public extension SuggestedPostMessageAttribute {
    
    static let commandDecline = "_suggest_decline"
    static let commandApprove = "_suggest_approve"
    static let commandChanges = "_suggest_changes"
}

public extension MessageReaction.Reaction {
    func toUpdate(_ file: TelegramMediaFile? = nil) -> UpdateMessageReaction {
        switch self {
        case let .custom(fileId):
            return .custom(fileId: fileId, file: file)
        case let .builtin(emoji):
            return .builtin(emoji)
        case .stars:
            return .stars
        }
    }
    var isEmpty: Bool {
        switch self {
        case let .builtin(value):
            return value.isEmpty
        default:
            return false
        }
    }
    var string: String {
        switch self {
        case let .builtin(value):
            return value
        default:
            return ""
        }
    }
}

public extension MessageId {
    var string: String  {
        return "_id_\(id)_\(peerId.id._internalGetInt64Value())"
    }
}

public extension ReplyMarkupMessageAttribute {
    var hasButtons:Bool {
        return !self.rows.isEmpty
    }
}

/// A predicate selecting which medias belong in a shared-media tab. Used to filter a rich message's
/// instant-page medias (`effectiveMedia`) down to the medias relevant for the given tab's tag.
