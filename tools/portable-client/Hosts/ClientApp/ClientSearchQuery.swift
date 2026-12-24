import Foundation
import Postbox
import TelegramCore

enum ClientSearchTab: String, CaseIterable {
    case chats = "-4", photos = "256", videos = "512", links = "8", music = "4", voice = "16", gifs = "128", files = "2"
    case downloads = "-3", channels = "-2", apps = "-1", posts = "0", publicPosts = "-5"

    var tags: MessageTags? { self == .posts ? nil : UInt32(rawValue).map { MessageTags(rawValue: $0) } }
    var isDirectory: Bool { [.downloads, .channels, .apps, .posts].contains(self) }
    var listsPeers: Bool { self == .channels || self == .apps }
    var takesFilters: Bool { !isDirectory && self != .publicPosts }

    func lists(_ peer: Peer) -> Bool {
        switch self {
        case .channels:
            if case .broadcast? = (peer as? TelegramChannel)?.info { return true }
            return false
        case .apps: return (peer as? TelegramUser)?.botInfo?.flags.contains(.hasWebApp) == true
        default: return true
        }
    }
}

struct ClientSearchQuery: Equatable {
    static let everywhere = "allChats"
    private static let scopes: [String: TelegramSearchPeersScope] = ["privateChats": .privateChats, "groupChats": .groups, "channels": .channels]

    var text = ""
    var tab = ClientSearchTab.chats
    var source = everywhere
    private(set) var chat: PeerId?
    private(set) var thread: Int64?
    private(set) var approved = ""

    var isActive: Bool { !text.isEmpty || tab != .chats || chat != nil }
    var findsPeers: Bool { !text.isEmpty && (tab.listsPeers || (tab == .chats && chat == nil)) }
    var findsMessages: Bool { isActive && (tab == .posts ? isApproved : !tab.isDirectory) }
    var isApproved: Bool { !text.isEmpty && approved == text }

    var hashtag: String? {
        guard let mark = text.first, mark == "#" || mark == "$", text.count > 1, !text.dropFirst().contains(where: { $0.isWhitespace || $0 == "#" || $0 == "$" }) else { return nil }
        return mark == "#" ? String(text.dropFirst()) : text
    }

    var location: SearchMessagesLocation {
        if !tab.takesFilters { return .general(scope: tab == .posts ? .globalPosts(allowPaidStars: nil) : .channels, groupId: nil, tags: nil, minDate: nil, maxDate: nil, folderId: nil, communityId: nil) }
        guard let chat else { return .general(scope: Self.scopes[source] ?? .everywhere, groupId: nil, tags: tab.tags, minDate: nil, maxDate: nil, folderId: nil, communityId: nil) }
        return .peer(peerId: chat, fromId: nil, tags: tab.tags, reactions: nil, threadId: thread, minDate: nil, maxDate: nil)
    }

    mutating func limit(to chat: PeerId?, thread: Int64? = nil) { (self.chat, self.thread) = (chat, chat == nil ? nil : thread) }

    mutating func approve() { approved = text }

    mutating func settle(hasDownloads: Bool) {
        if tab != .posts || approved != text { approved = "" }
        if (tab == .publicPosts && hashtag == nil) || (tab == .downloads && !hasDownloads) || (!tab.takesFilters && chat != nil) { tab = .chats }
    }

    func isRetyped(from other: ClientSearchQuery) -> Bool {
        var other = other
        other.text = text
        return other == self
    }
}
