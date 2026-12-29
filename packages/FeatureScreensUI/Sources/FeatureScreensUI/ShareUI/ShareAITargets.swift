import Foundation
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore

public struct ShareAITarget: Equatable {
    public let id: Int32
    public let title, status: String, peer: Peer, date: Int32
    public let badge: Bool
    public init(id: Int32, title: String, status: String, peer: Peer, date: Int32, badge: Bool = false) {
        (self.id, self.title, self.status) = (id, title, status)
        (self.peer, self.date, self.badge) = (peer, date, badge)
    }

    public static func == (lhs: ShareAITarget, rhs: ShareAITarget) -> Bool {
        lhs.id == rhs.id && lhs.title == rhs.title && lhs.status == rhs.status && lhs.date == rhs.date && lhs.badge == rhs.badge && lhs.peer.isEqual(rhs.peer)
    }
}

public enum ShareAIContent: Equatable {
    case messages([EngineMessage.Id])
    case text(String)
}

public enum ShareAITargets {
    public static let folderId: Int32 = 1_000_000_002
    public static let folder: ChatListFilter = .filter(id: folderId, title: ChatFolderTitle(text: L.shareAITargets.aiAgents, entities: [], enableAnimations: false), emoticon: nil, data: ChatListFilterData(isShared: false, hasSharedLinks: false, categories: [], excludeMuted: false, excludeRead: false, excludeArchived: true, includePeers: ChatListFilterIncludePeers(), excludePeers: [], color: nil))
    public static var list: ((any AccountContextProtocol) -> Signal<[ShareAITarget], NoError>)?
    public static var send: ((any AccountContextProtocol, Int32, ShareAIContent, String) -> Void)?

    public static func isFolder(_ filter: ChatListFilter) -> Bool {
        if case let .filter(id, _, _, _) = filter { return id == folderId }
        return false
    }

    public static func tabs(_ list: [ChatListFilter], hasTargets: Bool) -> [ChatListFilter] {
        let filtered = list.filter { !isFolder($0) }
        guard hasTargets else { return filtered }
        return (filtered.contains(.allChats) ? filtered : [.allChats] + filtered) + [folder]
    }

    public static func matching(_ targets: [ShareAITarget], query: String) -> [ShareAITarget] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let sorted = targets.sorted { $0.date == $1.date ? $0.id < $1.id : $0.date > $1.date }
        return trimmed.isEmpty ? sorted : sorted.filter { $0.title.localizedCaseInsensitiveContains(trimmed) }
    }
}
