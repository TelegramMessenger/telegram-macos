import Strings
import TelegramCore

public enum ChatHistoryEntryId : Hashable, ValueEquatable {
    case message(EngineRawMessage)
    case groupedPhotos(groupInfo: EngineMessage.GroupInfo)
    case unread
    case date(EngineMessage.Index)
    case undefined
    case empty(EngineMessage.Index)
    case maybeId(AnyHashable)
    case mediaId(AnyHashable, EngineRawMessage)
    case commentsHeader
    case repliesHeader
    case topThreadInset
    case userInfo
    case topicSeparator(EngineMessage.Index)
    case newThread(EngineMessage.Index)
    case bottom

    public func hash(into hasher: inout Hasher) {
        hasher.combine(stableIndex)
        switch self {
        case let .message(message):
            hasher.combine(message.stableId)
        case let .groupedPhotos(group):
            hasher.combine(group.stableId)
        case let .date(index), let .empty(index), let .topicSeparator(index), let .newThread(index):
            hasher.combine(index)
        case let .maybeId(id):
            hasher.combine(id)
        case let .mediaId(id, message):
            hasher.combine(id)
            hasher.combine(message.stableId)
        case .unread, .undefined, .commentsHeader, .repliesHeader, .topThreadInset, .userInfo, .bottom:
            break
        }
    }

    public func isValueEqual(to rhs: ChatHistoryEntryId) -> Bool {
        switch (self, rhs) {
        case let (.message(left), .message(right)):
            return left.stableId == right.stableId
        case let (.groupedPhotos(left), .groupedPhotos(right)):
            return left == right
        case let (.mediaId(leftId, leftMessage), .mediaId(rightId, rightMessage)):
            return leftId == rightId && leftMessage.stableId == rightMessage.stableId
        case let (.date(left), .date(right)), let (.empty(left), .empty(right)), let (.topicSeparator(left), .topicSeparator(right)), let (.newThread(left), .newThread(right)):
            return left == right
        case let (.maybeId(left), .maybeId(right)):
            return left == right
        case (.unread, .unread), (.undefined, .undefined), (.commentsHeader, .commentsHeader), (.repliesHeader, .repliesHeader), (.topThreadInset, .topThreadInset), (.userInfo, .userInfo), (.bottom, .bottom):
            return true
        default:
            return false
        }
    }
    
    public var stableIndex: UInt64 {
        let kind: UInt64 = switch self {
        case .message: 1
        case .groupedPhotos: 2
        case .unread: 3
        case .date: 4
        case .undefined: 5
        case .maybeId: 6
        case .commentsHeader: 7
        case .repliesHeader: 8
        case .topThreadInset: 9
        case .empty: 10
        case .mediaId: 11
        case .userInfo: 12
        case .topicSeparator: 13
        case .newThread: 14
        case .bottom: 15
        }
        return kind << 40
    }

}

public extension EngineRawMessage {
    var chatStableId: ChatHistoryEntryId {
        return ChatHistoryEntryId.message(self)
    }
}
