import ChatHistoryModel
import TelegramTheme
import TelegramUtils

extension ChatHistoryEntry.TopicType {
    public var title: String {
        switch self {
        case let .peer(peer):
            return peer._asPeer().displayTitle
        case let .topic(_, info):
            return info.title
        }
    }
    public var threadId: Int64 {
        switch self {
        case let .peer(peer):
            return peer.id.toInt64()
        case let .topic(threadId, _):
            return threadId
        }
    }
}
