import LoomCore
import LoomTelegramAPI

package final class StudioFixtureBackend: TelegramReadBackend {
    package struct Call: Equatable {
        package let source: String
        package let arguments: [String]
    }

    static let selfPeer = "peer:0:1000"
    package static let workChat = "peer:2:42"
    package static let friendChat = "peer:0:7"
    package static let familyChat = "peer:0:8"
    static let fixtureMessage = "message:2:42:0:7"

    package private(set) var calls: [Call] = []
    package var overrides: [String: Value]
    private let fallbackMock = TelegramReadMockBackend(mode: .populated)

    package init(overrides: [String: Value] = [:]) {
        self.overrides = overrides
    }

    package struct Chat: Decodable {
        package let peer: String
        let kind: String
        package let title: String
        let unread: Int
        let muted: Bool
        let work: Bool
        package let stageText: String
    }

    package struct Message: Decodable {
        let peer: String
        let id: Int
        let author: String
        let text: String
        let offset: Int
        let incoming: Bool
    }

    private struct PreviewAccount: Decodable {
        let chats: [Chat]
        let messages: [Message]
    }

    private static let account = StudioResources.decode(PreviewAccount.self, "preview-account.json")
    package static let chats = account.chats
    package static let messages = account.messages
    package static let base = 1_795_219_200

    static func messageID(_ peer: String, _ id: Int) -> String {
        "message:" + peer.dropFirst("peer:".count) + ":0:\(id)"
    }

    static func peerRecord(_ chat: Chat) -> Value {
        TelegramReadRecords.peer(id: .string(chat.peer), kind: chat.kind, title: chat.title)
    }

    static func messageRecord(_ item: Message) -> Value {
        TelegramReadRecords.message(id: .string(messageID(item.peer, item.id)), peerId: .string(item.peer),
                                    author: .record(LoomRecord(["title": .string(item.author)])), text: item.text,
                                    timestamp: base + item.offset, isIncoming: item.incoming)
    }

    static func chatRecord(_ chat: Chat) -> Value {
        let last = messages.filter { $0.peer == chat.peer }.map(\.offset).max().map { base + $0 }
        return TelegramReadRecords.chat(id: .string(chat.peer), peerId: .string(chat.peer), peer: peerRecord(chat), title: chat.title,
                                        lastMessageTimestamp: last, unreadCount: chat.unread, isUnread: chat.unread > 0, isMuted: chat.muted)
    }

    private static func chatPage(_ chats: [Chat], count: Int, cursor: Bool = true) -> Value {
        var fields: [String: Value] = ["items": .list(chats.prefix(count).map(chatRecord)), "hasEarlier": .bool(false),
                                       "hasLater": .bool(false), "isLoading": .bool(false)]
        if cursor { fields["nextCursor"] = .null }
        return .record(LoomRecord(fields))
    }

    package static func event(_ kind: TelegramEventKind, chat: String, message: String) -> TelegramEvent {
        let fixtureMessage = Self.message(message)
        let record = fixtureMessage.map(messageRecord) ?? .null
        let chatKind = chats.first { $0.peer == chat }?.kind
        let payload: Value
        var metadata = TelegramEventMetadata(chatKind: chatKind)
        switch kind {
        case .newMessage:
            let text = fixtureMessage?.text ?? ""
            let isIncoming = fixtureMessage?.incoming ?? true
            let isMention = text.lowercased().contains("@you")
            payload = TelegramEventRecords.newMessage(timestamp: base, peerId: chat, messageId: message, message: record,
                                                      isIncoming: isIncoming, isMention: isMention)
            metadata = TelegramEventMetadata(isIncoming: isIncoming, isMention: isMention, chatKind: chatKind, text: text)
        case .edit:
            payload = TelegramEventRecords.edit(timestamp: base, peerId: chat, messageId: message, message: record, editedAt: base)
            metadata = TelegramEventMetadata(chatKind: chatKind, text: fixtureMessage?.text)
        case .delete:
            payload = TelegramEventRecords.delete(timestamp: base, peerId: chat, messageIds: [message])
        case .reaction:
            payload = TelegramEventRecords.reaction(timestamp: base, peerId: chat, messageId: message, reactions: .list([]))
        case .readState:
            payload = TelegramEventRecords.readState(timestamp: base, peerId: chat, maxIncomingReadId: 7, maxOutgoingReadId: 6, unreadCount: 0)
        case .typing:
            let activity = TelegramEventRecords.typingActivity(peerId: friendChat, activity: "typing")
            payload = TelegramEventRecords.typing(timestamp: base, peerId: chat, activities: [activity])
        case .chatListChange:
            payload = TelegramEventRecords.chatListChange(timestamp: base, folder: "root", changeKind: "updated", peerIds: [chat])
            metadata = TelegramEventMetadata(folder: "root")
        case .call:
            payload = TelegramEventRecords.call(timestamp: base, peerId: chat, callId: "fixture-call", state: "ringing",
                                                isIncoming: true, isVideo: false)
            metadata = TelegramEventMetadata(isIncoming: true, callScope: "incoming")
        case .storyPosted:
            payload = TelegramEventRecords.storyPosted(timestamp: base, peerId: chat, storyId: 1, story: .null)
        }
        let messageId: TelegramReadMessageID?
        if case let .record(fields) = payload {
            messageId = fields["messageId"]?.asString.flatMap(TelegramReadMessageID.init)
        } else {
            messageId = nil
        }
        return TelegramEvent(kind: kind, timestamp: base, peerId: kind == .chatListChange ? nil : TelegramReadPeerID(chat),
                             messageId: messageId, payload: payload, metadata: metadata)
    }

    private static func message(_ id: String) -> Message? {
        messages.first { messageID($0.peer, $0.id) == id }
    }

    package func start(_ source: TelegramReadSource, arguments: TelegramReadArguments, emit: @escaping (Value) -> Void,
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

    package func value(_ source: TelegramReadSource, _ arguments: TelegramReadArguments) -> Value {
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
            return Self.chatPage(folder == "archive" ? [] : Self.chats, count: folder == "archive" ? 0 : count, cursor: false)
        case .chatsFolderChats:
            let folderId = arguments.integer(0) ?? 2
            let count = arguments.integer(1) ?? 30
            let filtered: [Chat]
            switch folderId {
            case 2: filtered = Self.chats.filter(\.work)
            case 3: filtered = Self.chats.filter { $0.peer == Self.familyChat }
            default: filtered = Self.chats
            }
            return Self.chatPage(filtered, count: count)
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
            return Self.chatPage(filtered, count: count)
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
            return Self.message(id).map(Self.messageRecord) ?? .null
        case .messagesPinned:
            let peer = arguments.peerId(0)?.string ?? Self.workChat
            let items = Self.messages.filter { $0.peer == peer }.suffix(2).map(Self.messageRecord)
            return TelegramReadRecords.page(items: .list(items), hasEarlier: false)
        case .messagesForDay:
            let peer = arguments.peerId(0)?.string ?? Self.workChat
            let date = arguments.dayDate(1)?.string ?? "2026-11-23"
            let items = Self.messages.filter { $0.peer == peer }.map(Self.messageRecord)
            return .record(LoomRecord(["date": .string(date), "items": .list(items), "hasEarlier": .bool(false), "hasLater": .bool(false), "nextCursor": .null]))
        case .messagesTranslate, .messagesSummarize:
            let id = arguments.messageId(0)?.string ?? Self.fixtureMessage
            let original = Self.message(id)?.text ?? "Bonjour ! Ready for review"
            if source == .messagesSummarize {
                return TelegramPowerQueryRecords.messageSummarizeResult(
                    messageId: id, toLang: arguments.string(1), summaryText: "Summary: \(original)", fromLang: "en", cached: true, available: true
                )
            }
            let toLang = arguments.string(1) ?? "en"
            let tone = arguments.string(2) ?? "neutral"
            return TelegramPowerQueryRecords.messageTranslation(
                messageId: id, toLang: toLang, tone: tone, originalText: original,
                translatedText: "[\(toLang)] \(original)", cached: false, available: true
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
