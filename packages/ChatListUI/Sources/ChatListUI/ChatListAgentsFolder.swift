import Localization
import Foundation
import Postbox
import TelegramCore

public enum ChatListAgentsFolder {
    public static let id: Int32 = 1_000_000_001

    public static let filter: ChatListFilter = .filter(id: id, title: ChatFolderTitle(text: strings().chatListAgentsFolderAgents, entities: [], enableAnimations: false), emoticon: nil, data: ChatListFilterData(isShared: false, hasSharedLinks: false, categories: [], excludeMuted: false, excludeRead: false, excludeArchived: true, includePeers: ChatListFilterIncludePeers(), excludePeers: [], color: nil))

    public static func isAgents(_ filter: ChatListFilter) -> Bool {
        if case let .filter(id, _, _, _) = filter {
            return id == ChatListAgentsFolder.id
        }
        return false
    }

    public static func tabs(_ list: [ChatListFilter], hasAgents: Bool) -> [ChatListFilter] {
        let list = list.filter { !isAgents($0) }
        guard hasAgents else {
            return list
        }
        return (list.contains(.allChats) ? list : [.allChats] + list) + [filter]
    }

    public static func movableTabs(_ tabs: [ChatListFilter]) -> Int {
        return tabs.filter { !isAgents($0) }.count
    }

    public static func showsAgents(in filter: ChatListFilter) -> Bool {
        return filter == .allChats || isAgents(filter)
    }

    public static func index(peerId: PeerId, id: Int32, timestamp: Int32, pinned: Int32?) -> ChatListIndex {
        let messageId = MessageId(peerId: peerId, namespace: Namespaces.Message.Local, id: pinned ?? (id + 1))
        if pinned != nil {
            return ChatListIndex(pinningIndex: 0, messageIndex: MessageIndex(id: messageId, timestamp: Int32.max - 1))
        }
        return ChatListIndex(pinningIndex: nil, messageIndex: MessageIndex(id: messageId, timestamp: timestamp))
    }
}
