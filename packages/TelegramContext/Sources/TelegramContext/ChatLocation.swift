import Foundation
import TelegramCore

public protocol ChatLocationContextHolder: AnyObject {
}

extension ChatReplyThreadMessage {
    public var effectiveTopId: EngineMessage.Id {
        return self.channelMessageId ?? EngineMessage.Id(peerId: self.peerId, namespace: Namespaces.Message.Cloud, id: Int32(clamping: self.threadId))
    }
}

public enum ChatLocation: Equatable {
    case peer(EnginePeer.Id)
    case thread(ChatReplyThreadMessage)
}

extension ChatLocation {
    
    public static func makeSaved(_ accountPeerId: EnginePeer.Id, peerId: EnginePeer.Id, isMonoforum: Bool = false) -> ChatLocation {
        return .makeSaved(accountPeerId, threadId: peerId.toInt64(), isMonoforum: isMonoforum)
    }
    
    public static func makeSaved(_ accountPeerId: EnginePeer.Id, threadId: Int64, isMonoforum: Bool = false) -> ChatLocation {
        return .thread(.init(peerId: accountPeerId, threadId: threadId, channelMessageId: nil, isChannelPost: false, isForumPost: false, isMonoforumPost: isMonoforum, maxMessage: nil, maxReadIncomingMessageId: nil, maxReadOutgoingMessageId: nil, unreadCount: 0, initialFilledHoles: IndexSet(), initialAnchor: .automatic, isNotAvailable: false))
    }
    
    public var peerId: EnginePeer.Id {
        switch self {
        case let .peer(peerId):
            return peerId
        case let .thread(data):
            return data.peerId
        }
    }
    public var threadId: Int64? {
        return self.threadMessage?.threadId
    }
    public var threadMsgId: EngineMessage.Id? {
        return self.threadMessage?.effectiveTopId
    }
    public var threadMessage: ChatReplyThreadMessage? {
        switch self {
        case .peer:
            return nil
        case let .thread(replyThreadMessage):
            return replyThreadMessage
        }
    }

}

extension ChatLocation : Hashable {
    public func hash(into hasher: inout Hasher) {
    }
}
