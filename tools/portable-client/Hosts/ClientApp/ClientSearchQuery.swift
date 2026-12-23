import Foundation
import Postbox
import TelegramCore

enum ClientSearchTab: String, CaseIterable {
    case chats = "-4", photos = "256", videos = "512", links = "8", music = "4", voice = "16", gifs = "128", files = "2"

    var tags: MessageTags? { UInt32(rawValue).map { MessageTags(rawValue: $0) } }
}

struct ClientSearchDates: Equatable {
    private(set) var first: Int32?
    private(set) var last: Int32?

    var isEmpty: Bool { first == nil && last == nil }
    var isOneDay: Bool { first != nil && first == last }

    init() {}

    init(day: Date, calendar: Calendar = .current) {
        first = Int32(calendar.startOfDay(for: day).timeIntervalSince1970)
        last = first
    }

    mutating func start(_ day: Int32?) {
        first = day
        if let first, let last, last < first { self.last = nil }
    }

    mutating func end(_ day: Int32?) {
        last = day
        if let first, let last, last < first { self.first = nil }
    }

    func end(calendar: Calendar = .current) -> Int32? {
        last.flatMap { calendar.date(byAdding: .day, value: 1, to: Date(timeIntervalSince1970: Double($0))) }.map { Int32($0.timeIntervalSince1970) - 1 }
    }
}

struct ClientSearchQuery: Equatable {
    static let everywhere = "allChats"
    private static let scopes: [String: TelegramSearchPeersScope] = ["privateChats": .privateChats, "groupChats": .groups, "channels": .channels]

    var text = ""
    var tab = ClientSearchTab.chats
    var source = everywhere
    var dates = ClientSearchDates()
    private(set) var chat: PeerId?
    private(set) var sender: PeerId?

    var hasFilters: Bool { chat != nil || !dates.isEmpty }
    var isActive: Bool { !text.isEmpty || tab != .chats || hasFilters }
    var findsPeers: Bool { !text.isEmpty && tab == .chats && !hasFilters }

    var location: SearchMessagesLocation {
        guard let chat else { return .general(scope: Self.scopes[source] ?? .everywhere, groupId: nil, tags: tab.tags, minDate: dates.first, maxDate: dates.end(), folderId: nil, communityId: nil) }
        return .peer(peerId: chat, fromId: sender, tags: tab.tags, reactions: nil, threadId: nil, minDate: dates.first, maxDate: dates.end())
    }

    mutating func limit(to chat: PeerId?, sender: PeerId? = nil) { (self.chat, self.sender) = (chat, chat == nil ? nil : sender) }

    func accepts(author: PeerId?) -> Bool { sender == nil || sender == author }

    func isRetyped(from other: ClientSearchQuery) -> Bool {
        var other = other
        other.text = text
        return other == self
    }
}
