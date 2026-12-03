import Foundation
import LoomCore
import LoomPlugins
import LoomTelegramAPI

public final class StudioFixtureBackend: TelegramReadBackend {
    public struct Call: Equatable {
        public let source: String
        public let arguments: [String]
    }

    public static let selfPeer = "peer:0:1000"
    public static let workChat = "peer:2:42"
    public static let backendChat = "peer:2:43"
    public static let friendChat = "peer:0:7"
    public static let familyChat = "peer:0:8"
    public static let newsChannel = "peer:2:50"
    public static let fixtureMessage = "message:2:42:0:7"

    public private(set) var calls: [Call] = []
    public var overrides: [String: Value]
    private let fallbackMock = TelegramReadMockBackend(mode: .populated)

    public init(overrides: [String: Value] = [:]) {
        self.overrides = overrides
    }

    struct Chat {
        let peer: String
        let kind: String
        let title: String
        let unread: Int
        let muted: Bool
        let work: Bool
    }

    static let chats: [Chat] = [
        Chat(peer: workChat, kind: "group", title: "Design Team", unread: 5, muted: false, work: true),
        Chat(peer: backendChat, kind: "group", title: "Backend", unread: 2, muted: false, work: true),
        Chat(peer: friendChat, kind: "user", title: "Anna", unread: 1, muted: false, work: false),
        Chat(peer: familyChat, kind: "user", title: "Mom", unread: 0, muted: false, work: false),
        Chat(peer: newsChannel, kind: "channel", title: "Rust News", unread: 12, muted: true, work: false)
    ]

    static let base = 1_795_219_200

    static let messages: [(peer: String, id: Int, author: String, text: String, offset: Int, incoming: Bool)] = [
        (workChat, 3, "Max", "Kickoff notes are in the doc", -86_400, true),
        (workChat, 4, "You", "Thanks, reading now", -86_000, false),
        (workChat, 5, "Lena", "@you can you review the onboarding flow?", -7_200, true),
        (workChat, 6, "Max", "Standup moved to 11:00", -3_600, true),
        (workChat, 7, "Lena", "Bonjour ! Ready for review", -600, true),
        (backendChat, 11, "Igor", "@you the deploy is blocked on your approval", -5_400, true),
        (backendChat, 12, "You", "Looking", -5_000, false),
        (backendChat, 13, "Igor", "Invoice from the hosting provider attached", -1_800, true),
        (friendChat, 21, "Anna", "Dinner on Friday?", -900, true),
        (familyChat, 31, "Mom", "Call me when you can", -172_800, true),
        (newsChannel, 41, "Rust News", "Rust 2.0 released", -300, true)
    ]

    static func messageID(_ peer: String, _ id: Int) -> String {
        "message:" + peer.dropFirst("peer:".count) + ":0:\(id)"
    }

    static func peerRecord(_ chat: Chat) -> Value {
        TelegramReadRecords.peer(id: .string(chat.peer), kind: chat.kind, title: chat.title)
    }

    static func messageRecord(_ item: (peer: String, id: Int, author: String, text: String, offset: Int, incoming: Bool)) -> Value {
        TelegramReadRecords.message(id: .string(messageID(item.peer, item.id)), peerId: .string(item.peer),
                                    author: .record(LoomRecord(["title": .string(item.author)])), text: item.text,
                                    timestamp: base + item.offset, isIncoming: item.incoming)
    }

    static func chatRecord(_ chat: Chat) -> Value {
        let last = messages.filter { $0.peer == chat.peer }.map(\.offset).max().map { base + $0 }
        return TelegramReadRecords.chat(id: .string(chat.peer), peerId: .string(chat.peer), peer: peerRecord(chat), title: chat.title,
                                        lastMessageTimestamp: last, unreadCount: chat.unread, isUnread: chat.unread > 0, isMuted: chat.muted)
    }

    static func event(_ kind: TelegramEventKind, chat: LoomPluginPeer, message: LoomPluginMessage) -> TelegramEvent {
        let fixtureMessage = messages.first { messageID($0.peer, $0.id) == message.id }
        let record = fixtureMessage.map(messageRecord) ?? .null
        let chatKind = chats.first { $0.peer == chat.id }?.kind
        let payload: Value
        let metadata: TelegramEventMetadata
        switch kind {
        case .newMessage:
            let text = fixtureMessage?.text ?? ""
            let isIncoming = fixtureMessage?.incoming ?? true
            let isMention = text.lowercased().contains("@you")
            payload = TelegramEventRecords.newMessage(timestamp: base, peerId: chat.id, messageId: message.id, message: record,
                                                      isIncoming: isIncoming, isMention: isMention)
            metadata = TelegramEventMetadata(isIncoming: isIncoming, isMention: isMention, chatKind: chatKind, text: text)
        case .edit:
            payload = TelegramEventRecords.edit(timestamp: base, peerId: chat.id, messageId: message.id, message: record, editedAt: base)
            metadata = TelegramEventMetadata(chatKind: chatKind, text: fixtureMessage?.text)
        case .delete:
            payload = TelegramEventRecords.delete(timestamp: base, peerId: chat.id, messageIds: [message.id])
            metadata = TelegramEventMetadata(chatKind: chatKind)
        case .reaction:
            payload = TelegramEventRecords.reaction(timestamp: base, peerId: chat.id, messageId: message.id, reactions: .list([]))
            metadata = TelegramEventMetadata(chatKind: chatKind)
        case .readState:
            payload = TelegramEventRecords.readState(timestamp: base, peerId: chat.id, maxIncomingReadId: 7, maxOutgoingReadId: 6, unreadCount: 0)
            metadata = TelegramEventMetadata(chatKind: chatKind)
        case .typing:
            let activity = TelegramEventRecords.typingActivity(peerId: friendChat, activity: "typing")
            payload = TelegramEventRecords.typing(timestamp: base, peerId: chat.id, activities: [activity])
            metadata = TelegramEventMetadata(chatKind: chatKind)
        case .chatListChange:
            payload = TelegramEventRecords.chatListChange(timestamp: base, folder: "root", changeKind: "updated", peerIds: [chat.id])
            metadata = TelegramEventMetadata(folder: "root")
        case .call:
            payload = TelegramEventRecords.call(timestamp: base, peerId: chat.id, callId: "fixture-call", state: "ringing",
                                                isIncoming: true, isVideo: false)
            metadata = TelegramEventMetadata(isIncoming: true, callScope: "incoming")
        case .storyPosted:
            payload = TelegramEventRecords.storyPosted(timestamp: base, peerId: chat.id, storyId: 1, story: .null)
            metadata = TelegramEventMetadata(chatKind: chatKind)
        }
        let messageId: TelegramReadMessageID?
        if case let .record(fields) = payload {
            messageId = fields["messageId"]?.asString.flatMap(TelegramReadMessageID.init)
        } else {
            messageId = nil
        }
        return TelegramEvent(kind: kind, timestamp: base, peerId: kind == .chatListChange ? nil : TelegramReadPeerID(chat.id),
                             messageId: messageId, payload: payload, metadata: metadata)
    }

    public func start(_ source: TelegramReadSource, arguments: TelegramReadArguments, emit: @escaping (Value) -> Void,
                      complete: @escaping () -> Void) -> () -> Void {
        var shown: [String] = []
        for index in 0..<8 where arguments.contains(index) {
            shown.append(arguments.string(index) ?? arguments.integer(index).map(String.init) ?? arguments.bool(index).map { $0 ? "true" : "false" } ?? "nil")
        }
        calls.append(Call(source: source.rawValue, arguments: shown))
        emit(value(source, arguments))
        complete()
        return {}
    }

    func value(_ source: TelegramReadSource, _ arguments: TelegramReadArguments) -> Value {
        if let override = overrides[source.rawValue] {
            if case let .record(fields) = override, let inner = fields["value"] { return inner }
            return override
        }
        switch source {
        case .starsBalance:
            return TelegramReadRecords.starsBalance(amount: "125", nanos: 0, isPending: false, isLoading: false)
        case .chatsList:
            let folder = arguments.string(0) ?? "root"
            let count = arguments.integer(1) ?? 30
            let items = folder == "archive" ? [] : Self.chats.prefix(count).map(Self.chatRecord)
            return .record(LoomRecord(["items": .list(Array(items)), "hasEarlier": .bool(false), "hasLater": .bool(false), "isLoading": .bool(false)]))
        case .chatsFolderChats:
            let folderId = arguments.integer(0) ?? 2
            let count = arguments.integer(1) ?? 30
            let filtered: [Chat]
            switch folderId {
            case 2: filtered = Self.chats.filter(\.work)
            case 3: filtered = Self.chats.filter { $0.peer == Self.familyChat }
            default: filtered = Self.chats
            }
            return .record(LoomRecord(["items": .list(filtered.prefix(count).map(Self.chatRecord)), "hasEarlier": .bool(false), "hasLater": .bool(false), "isLoading": .bool(false), "nextCursor": .null]))
        case .chatsFiltered:
            let filter = arguments.string(0) ?? "all"
            let count = arguments.integer(2) ?? 30
            let filtered: [Chat]
            switch filter {
            case "unread": filtered = Self.chats.filter { $0.unread > 0 }
            case "muted": filtered = Self.chats.filter(\.muted)
            case "unmuted": filtered = Self.chats.filter { !$0.muted }
            case "groups": filtered = Self.chats.filter { $0.kind == "group" }
            case "channels": filtered = Self.chats.filter { $0.kind == "channel" }
            case "users", "contacts": filtered = Self.chats.filter { $0.kind == "user" }
            case "archived": filtered = []
            default: filtered = Self.chats
            }
            return .record(LoomRecord(["items": .list(filtered.prefix(count).map(Self.chatRecord)), "hasEarlier": .bool(false), "hasLater": .bool(false), "isLoading": .bool(false), "nextCursor": .null]))
        case .chatsUnreadSummary:
            let unreadChats = Self.chats.filter { $0.unread > 0 }.count
            let unreadMessages = Self.chats.reduce(0) { $0 + $1.unread }
            return .record(LoomRecord(["unreadMessages": .int(unreadMessages), "unreadChats": .int(unreadChats),
                                       "totalUnreadMessages": .int(unreadMessages), "totalUnreadChats": .int(unreadChats)]))
        case .chatsPeerUnread:
            let peer = arguments.peerId(0)?.string ?? Self.workChat
            let chat = Self.chats.first { $0.peer == peer }
            let count = chat?.unread ?? 0
            return .record(LoomRecord(["peerId": .string(peer), "unreadCount": .int(count), "isMarkedUnread": .bool(false),
                                       "isUnread": .bool(count > 0), "isMuted": .bool(chat?.muted ?? false),
                                       "unreadMentions": .int(peer == Self.workChat ? 1 : 0), "unreadReactions": .int(0), "unreadPollVotes": .int(0)]))
        case .chatsPeers:
            return .record(LoomRecord(["peers": .list(Self.chats.map(Self.peerRecord)), "hasEarlier": .bool(false)]))
        case .chatsUnreadPeerIds:
            return .list(Self.chats.filter { $0.unread > 0 }.map { .string($0.peer) })
        case .chatsFolders, .chatsWatchFolders:
            return .list([
                .record(LoomRecord(["id": .int(0), "title": .null, "emoticon": .null])),
                .record(LoomRecord(["id": .int(2), "title": .string("Work"), "emoticon": .string("💼")])),
                .record(LoomRecord(["id": .int(3), "title": .string("Family"), "emoticon": .null]))
            ])
        case .chatsLastMessages:
            let peer = arguments.peerId(0)?.string
            let count = arguments.integer(1) ?? 30
            return .list(Self.messages.filter { $0.peer == peer }.suffix(count).map(Self.messageRecord))
        case .messagesGet:
            let id = arguments.messageId(0)?.string ?? Self.fixtureMessage
            return Self.messages.first { Self.messageID($0.peer, $0.id) == id }.map(Self.messageRecord) ?? .null
        case .messagesPinned:
            let peer = arguments.peerId(0)?.string ?? Self.workChat
            let items = Self.messages.filter { $0.peer == peer }.suffix(2).map(Self.messageRecord)
            return TelegramReadRecords.page(items: .list(items), hasEarlier: false)
        case .messagesForDay:
            let peer = arguments.peerId(0)?.string ?? Self.workChat
            let date = arguments.dayDate(1)?.string ?? "2026-11-23"
            let items = Self.messages.filter { $0.peer == peer }.map(Self.messageRecord)
            return .record(LoomRecord(["date": .string(date), "items": .list(items), "hasEarlier": .bool(false), "hasLater": .bool(false), "nextCursor": .null]))
        case .messagesTranslate:
            let id = arguments.messageId(0)?.string ?? Self.fixtureMessage
            let toLang = arguments.string(1) ?? "en"
            let tone = arguments.string(2) ?? "neutral"
            let original = Self.messages.first { Self.messageID($0.peer, $0.id) == id }?.text ?? "Bonjour ! Ready for review"
            return TelegramPowerQueryRecords.messageTranslation(
                messageId: id, toLang: toLang, tone: tone, originalText: original,
                translatedText: "[\(toLang)] \(original)", cached: false, available: true
            )
        case .messagesSummarize:
            let id = arguments.messageId(0)?.string ?? Self.fixtureMessage
            let toLang = arguments.string(1)
            let original = Self.messages.first { Self.messageID($0.peer, $0.id) == id }?.text ?? "Bonjour ! Ready for review"
            return TelegramPowerQueryRecords.messageSummarizeResult(
                messageId: id, toLang: toLang, summaryText: "Summary: \(original)", fromLang: "en", cached: true, available: true
            )
        case .messagesSearch:
            let peer = arguments.peerId(0)?.string
            let query = (arguments.string(1) ?? "").lowercased()
            let limit = arguments.integer(2) ?? 20
            let found = Self.messages.filter { (peer == nil || $0.peer == peer) && (query.isEmpty || $0.text.lowercased().contains(query)) }
            return .record(LoomRecord(["messages": .list(found.suffix(limit).reversed().map(Self.messageRecord)), "totalCount": .int(found.count), "isComplete": .bool(true)]))
        case .messagesSearchCount:
            let peer = arguments.peerId(0)?.string
            let query = (arguments.string(1) ?? "").lowercased()
            return .int(Self.messages.filter { (peer == nil || $0.peer == peer) && $0.text.lowercased().contains(query) }.count)
        case .searchMessages:
            let query = (arguments.string(0) ?? "").lowercased()
            let peer = arguments.peerId(2)?.string
            let count = arguments.integer(3) ?? 30
            let found = Self.messages.filter { (peer == nil || $0.peer == peer) && (query.isEmpty || $0.text.lowercased().contains(query)) }
            return .record(LoomRecord(["messages": .list(found.suffix(count).reversed().map(Self.messageRecord)), "totalCount": .int(found.count), "isComplete": .bool(true), "nextCursor": .null]))
        case .searchRanked:
            let query = arguments.string(0) ?? "review"
            let count = arguments.integer(5) ?? 20
            let titles = Dictionary(uniqueKeysWithValues: Self.chats.map { ($0.peer, $0.title) })
            let docs = Self.messages.map { item in
                TelegramSearchDocument(
                    peerId: item.peer,
                    chatTitle: titles[item.peer] ?? "Chat",
                    messageId: Self.messageID(item.peer, item.id),
                    text: item.text,
                    timestamp: Self.base + item.offset,
                    messageValue: Self.messageRecord(item)
                )
            }
            return TelegramRankedSearchEngine.searchSync(query: query, documents: docs, count: count)
        case .searchChats:
            let query = (arguments.string(0) ?? "").lowercased()
            let found = Self.chats.filter { query.isEmpty || $0.title.lowercased().contains(query) }
            return .list(found.map(Self.peerRecord))
        case .analyticsMessageStats:
            let peer = arguments.peerId(0)?.string ?? Self.workChat
            let samples = Self.messages.filter { $0.peer == peer }.map { item in
                TelegramAnalyticsSample(
                    id: Self.messageID(item.peer, item.id),
                    peerId: item.peer,
                    authorId: "author:\(item.author.lowercased())",
                    authorTitle: item.author,
                    text: item.text,
                    timestamp: Self.base + item.offset
                )
            }
            return TelegramMessageAnalyticsEngine.computeSync(
                peerId: peer,
                samples: samples,
                from: arguments.int32(1).map(Int.init),
                to: arguments.int32(2).map(Int.init),
                maxMessages: arguments.integer(3) ?? 2000,
                topWordsLimit: arguments.integer(4) ?? 20
            )
        case .profileSelf:
            return TelegramReadRecords.peer(id: .string(Self.selfPeer), kind: "user", title: "You", username: .string("you"))
        case .profilePeer:
            let peer = arguments.peerId(0)?.string
            return Self.chats.first { $0.peer == peer }.map(Self.peerRecord) ?? .null
        case .contactsList:
            return .list(Self.chats.filter { $0.kind == "user" }.map(Self.peerRecord))
        case .contactsWithPresence:
            let anna = Self.chats.first { $0.peer == Self.friendChat }!
            let mom = Self.chats.first { $0.peer == Self.familyChat }!
            return .list([
                .record(LoomRecord(["peer": Self.peerRecord(anna), "presence": TelegramReadRecords.presence(status: "online", isOnline: true, lastSeenAt: Self.base)])),
                .record(LoomRecord(["peer": Self.peerRecord(mom), "presence": TelegramReadRecords.presence(status: "recently", isOnline: false, lastSeenAt: Self.base - 7200)]))
            ])
        case .callsHistory:
            let scope = arguments.string(0) ?? "all"
            let anna = Self.chats.first { $0.peer == Self.friendChat }!
            let mom = Self.chats.first { $0.peer == Self.familyChat }!
            let missed = TelegramReadRecords.callItem(id: .string("message:0:7:0:4"), peerId: .string(Self.friendChat), peer: Self.peerRecord(anna), timestamp: Self.base - 900, isIncoming: true, isVideo: false, duration: nil, discardReason: "missed", count: 1, messageIds: .list([.string("message:0:7:0:4")]))
            let answered = TelegramReadRecords.callItem(id: .string("message:0:8:0:5"), peerId: .string(Self.familyChat), peer: Self.peerRecord(mom), timestamp: Self.base - 7200, isIncoming: false, isVideo: false, duration: 240, discardReason: "hangup", count: 1, messageIds: .list([.string("message:0:8:0:5")]))
            return TelegramReadRecords.page(items: .list(scope == "missed" ? [missed] : [missed, answered]), hasEarlier: false)
        default:
            var emitted: Value = .null
            _ = fallbackMock.start(source, arguments: arguments, emit: { emitted = $0 }, complete: {})
            return emitted
        }
    }
}
