import TelegramCore

package enum ChatListAgentsFolder {
    package static let id: Int32 = 1_000_000_001

    package static let filter: ChatListFilter = .filter(id: id, title: ChatFolderTitle(text: L.chatList.agentsFolderAgents, entities: [], enableAnimations: false), emoticon: nil, data: ChatListFilterData(isShared: false, hasSharedLinks: false, categories: [], excludeMuted: false, excludeRead: false, excludeArchived: true, includePeers: ChatListFilterIncludePeers(), excludePeers: [], color: nil))

    package static func isAgents(_ filter: ChatListFilter) -> Bool {
        if case let .filter(id, _, _, _) = filter {
            return id == ChatListAgentsFolder.id
        }
        return false
    }

    package static func tabs(_ list: [ChatListFilter], hasAgents: Bool) -> [ChatListFilter] {
        let list = list.filter { !isAgents($0) }
        guard hasAgents else {
            return list
        }
        return (list.contains(.allChats) ? list : [.allChats] + list) + [filter]
    }

    package static func showsAgents(in filter: ChatListFilter) -> Bool {
        return filter == .allChats || isAgents(filter)
    }

    package static func index(peerId: EnginePeer.Id, id: Int32, timestamp: Int32, pinned: Int32?) -> EngineChatListIndex {
        let messageId = EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Local, id: pinned ?? (id + 1))
        if pinned != nil {
            return EngineChatListIndex(pinningIndex: 0, messageIndex: EngineMessage.Index(id: messageId, timestamp: Int32.max - 1))
        }
        return EngineChatListIndex(pinningIndex: nil, messageIndex: EngineMessage.Index(id: messageId, timestamp: timestamp))
    }
}
