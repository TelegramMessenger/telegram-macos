import Foundation
import Postbox
import TelegramCore

enum ClientSearchTab: String, CaseIterable {
    case chats = "-4", photos = "256", videos = "512", links = "8", music = "4", voice = "16", gifs = "128", files = "2"

    var tags: MessageTags? { UInt32(rawValue).map { MessageTags(rawValue: $0) } }
}

struct ClientSearchQuery: Equatable {
    static let everywhere = "allChats"
    private static let scopes: [String: TelegramSearchPeersScope] = ["privateChats": .privateChats, "groupChats": .groups, "channels": .channels]

    var text = ""
    var tab = ClientSearchTab.chats
    var source = everywhere
    private(set) var chat: PeerId?
    private(set) var thread: Int64?

    var isActive: Bool { !text.isEmpty || tab != .chats || chat != nil }
    var findsPeers: Bool { !text.isEmpty && tab == .chats && chat == nil }

    var location: SearchMessagesLocation {
        guard let chat else { return .general(scope: Self.scopes[source] ?? .everywhere, groupId: nil, tags: tab.tags, minDate: nil, maxDate: nil, folderId: nil, communityId: nil) }
        return .peer(peerId: chat, fromId: nil, tags: tab.tags, reactions: nil, threadId: thread, minDate: nil, maxDate: nil)
    }

    mutating func limit(to chat: PeerId?, thread: Int64? = nil) { (self.chat, self.thread) = (chat, chat == nil ? nil : thread) }

    func isRetyped(from other: ClientSearchQuery) -> Bool {
        var other = other
        other.text = text
        return other == self
    }
}
