import Postbox
import TelegramCore

enum ChatListAgentsFolder {
    static let id: Int32 = 1_000_000_001

    static let filter: ChatListFilter = .filter(id: id, title: ChatFolderTitle(text: L.chatList.agentsFolderAgents, entities: [], enableAnimations: false), emoticon: nil, data: ChatListFilterData(isShared: false, hasSharedLinks: false, categories: [], excludeMuted: false, excludeRead: false, excludeArchived: true, includePeers: ChatListFilterIncludePeers(), excludePeers: [], color: nil))

    static func isAgents(_ filter: ChatListFilter) -> Bool {
        if case let .filter(id, _, _, _) = filter {
            return id == ChatListAgentsFolder.id
        }
        return false
    }

    static func tabs(_ list: [ChatListFilter], hasAgents: Bool) -> [ChatListFilter] {
        let list = list.filter { !isAgents($0) }
        guard hasAgents else {
            return list
        }
        return (list.contains(.allChats) ? list : [.allChats] + list) + [filter]
    }

    static func showsAgents(in filter: ChatListFilter) -> Bool {
        return filter == .allChats || isAgents(filter)
    }

    static func index(peerId: PeerId, id: Int32, timestamp: Int32, pinned: Int32?) -> ChatListIndex {
        let messageId = MessageId(peerId: peerId, namespace: Namespaces.Message.Local, id: pinned ?? (id + 1))
        if pinned != nil {
            return ChatListIndex(pinningIndex: 0, messageIndex: MessageIndex(id: messageId, timestamp: Int32.max - 1))
        }
        return ChatListIndex(pinningIndex: nil, messageIndex: MessageIndex(id: messageId, timestamp: timestamp))
    }
}
