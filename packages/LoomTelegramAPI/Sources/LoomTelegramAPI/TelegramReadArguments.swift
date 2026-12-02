import Foundation
import LoomCore

public struct TelegramReadParameter {
    public enum Kind: Equatable {
        case string, bool, integer, count, offset, int32, int64, peerId, messageId, mediaId
        case chatFolder, stickerNamespace, packNamespace, packName, stickerScope
        case dayDate, tzOffset, cursor, messageCursor, chatCursor, mediaFilter, searchFilter, searchScope, chatFilter
        case memberFilter, callScope, emojiCategoryKind, giftFilter, giftSort, reactionKey, messageLink
        case eventFilter, callEventScope, translationTone, windowDirection, starsDirection, starsCount
        case writeText, draftText, pollQuestion, pollOptions, scheduleTimestamp, muteDuration
        case analyticsMaxMessages, topWordsLimit, contextWindow, threadDepth
        case strings, int64s, peerIds, messageIds, nonemptyMessageIds

        public var choices: [String] {
            switch self {
            case .chatFolder: return ["root", "archive"]
            case .stickerNamespace, .packNamespace: return ["stickers", "masks", "emoji"]
            case .stickerScope: return ["installed", "remote", "all"]
            case .mediaFilter: return TelegramReadArguments.mediaFilters.sorted()
            case .searchFilter: return TelegramReadArguments.searchFilters.sorted()
            case .searchScope: return TelegramReadArguments.searchScopes.sorted()
            case .chatFilter: return TelegramReadArguments.chatFilters.sorted()
            case .memberFilter: return TelegramReadArguments.memberFilters.sorted()
            case .callScope: return TelegramReadArguments.callScopes.sorted()
            case .emojiCategoryKind: return TelegramReadArguments.emojiCategoryKinds.sorted()
            case .giftFilter: return TelegramReadArguments.giftFilters.sorted()
            case .giftSort: return TelegramReadArguments.giftSorts.sorted()
            case .eventFilter: return TelegramReadArguments.eventFilters.sorted()
            case .callEventScope: return TelegramReadArguments.callEventScopes.sorted()
            case .translationTone: return TelegramReadArguments.translationTones.sorted()
            case .windowDirection: return TelegramReadArguments.windowDirections.sorted()
            case .starsDirection: return TelegramReadArguments.starsDirections.sorted()
            default: return []
            }
        }

        public var typeName: String {
            switch self {
            case .string, .writeText, .draftText, .pollQuestion: return "string"
            case .bool: return "bool"
            case .integer: return "int"
            case .count: return "int (1…200)"
            case .starsCount: return "int (1…50)"
            case .offset: return "int (0…100000)"
            case .int32: return "int32"
            case .int64: return "int64 (decimal string)"
            case .tzOffset: return "int (-43200…50400)"
            case .scheduleTimestamp: return "int (Unix time)"
            case .muteDuration: return "int (seconds)"
            case .analyticsMaxMessages: return "int (1…5000)"
            case .topWordsLimit: return "int (1…50)"
            case .contextWindow: return "int (0…50)"
            case .threadDepth: return "int (1…8)"
            case .peerId: return "peerId"
            case .messageId: return "messageId"
            case .mediaId: return "mediaId"
            case .packName: return "packName"
            case .dayDate: return "string (YYYY-MM-DD)"
            case .cursor: return "string (cursor)"
            case .messageCursor: return "string (message cursor)"
            case .chatCursor: return "string (chat cursor)"
            case .reactionKey: return "string (reaction key)"
            case .messageLink: return "string (message link)"
            case .chatFolder, .stickerNamespace, .packNamespace, .stickerScope, .mediaFilter, .searchFilter, .searchScope,
                 .chatFilter, .memberFilter, .callScope, .emojiCategoryKind, .giftFilter, .giftSort,
                 .eventFilter, .callEventScope, .translationTone, .windowDirection, .starsDirection:
                return choices.map { "\"\($0)\"" }.joined(separator: " | ")
            case .strings, .pollOptions: return "[string]"
            case .int64s: return "[int64]"
            case .peerIds: return "[peerId]"
            case .messageIds, .nonemptyMessageIds: return "[messageId]"
            }
        }
    }

    public let name: String
    public let kind: Kind
    public let omittable: Bool
    public let nullable: Bool

    public var displayType: String {
        let type = kind.typeName
        guard nullable else { return type }
        return kind.choices.isEmpty ? type + "?" : type + " | nil"
    }

    init(_ name: String, _ kind: Kind, omittable: Bool = false, nullable: Bool = false) {
        self.name = name
        self.kind = kind
        self.omittable = omittable
        self.nullable = nullable
    }
}

public struct TelegramReadArguments {
    private let values: [Value]
    public var rawValues: [Value] { values }

    init?(_ parameters: [TelegramReadParameter], _ values: [Value]) {
        guard values.count <= parameters.count else { return nil }
        for (index, parameter) in parameters.enumerated() {
            guard index < values.count else {
                if parameter.omittable { continue }
                return nil
            }
            let value = values[index]
            if parameter.nullable && value == .null { continue }
            guard Self.valid(value, as: parameter.kind) else { return nil }
        }
        self.values = values
    }

    public func contains(_ index: Int) -> Bool { values.indices.contains(index) }
    public func string(_ index: Int) -> String? {
        guard contains(index), case let .string(value) = values[index] else { return nil }
        return value
    }
    public func bool(_ index: Int) -> Bool? {
        guard contains(index), case let .bool(value) = values[index] else { return nil }
        return value
    }
    public func integer(_ index: Int) -> Int? {
        guard contains(index), case let .int(value) = values[index] else { return nil }
        return value
    }
    public func int32(_ index: Int) -> Int32? { integer(index).flatMap(Int32.init(exactly:)) }
    public func int64(_ index: Int) -> Int64? { string(index).flatMap(Int64.init) }
    public func peerId(_ index: Int) -> TelegramReadPeerID? { string(index).flatMap(TelegramReadPeerID.init) }
    public func messageId(_ index: Int) -> TelegramReadMessageID? { string(index).flatMap(TelegramReadMessageID.init) }
    public func mediaId(_ index: Int) -> TelegramReadMediaID? { string(index).flatMap(TelegramReadMediaID.init) }
    public func dayDate(_ index: Int) -> TelegramReadDayDate? { string(index).flatMap(TelegramReadDayDate.init) }
    public func messageCursor(_ index: Int) -> TelegramReadMessageCursor? { string(index).flatMap(TelegramReadMessageCursor.init) }
    public func chatCursor(_ index: Int) -> TelegramReadChatCursor? { string(index).flatMap(TelegramReadChatCursor.init) }
    public func messageLink(_ index: Int) -> TelegramReadMessageLink? { string(index).flatMap(TelegramReadMessageLink.init) }

    public func strings(_ index: Int) -> [String]? {
        guard contains(index), case let .list(values) = values[index] else { return nil }
        return values.map(\.text)
    }

    public func int64s(_ index: Int) -> [Int64]? { strings(index)?.compactMap(Int64.init) }
    public func peerIds(_ index: Int) -> [TelegramReadPeerID]? { strings(index)?.compactMap(TelegramReadPeerID.init) }
    public func messageIds(_ index: Int) -> [TelegramReadMessageID]? { strings(index)?.compactMap(TelegramReadMessageID.init) }

    func excludingHiddenPeers(_ hidden: Set<String>, parameters: [TelegramReadParameter]) -> Self? {
        var visible = values
        for (index, parameter) in parameters.prefix(values.count).enumerated() {
            switch parameter.kind {
            case .peerId:
                if let id = peerId(index), hidden.contains(id.string) { return nil }
            case .messageId:
                if let id = messageId(index), hidden.contains(id.peer.string) { return nil }
            case .messageCursor:
                if let cursor = messageCursor(index), hidden.contains(cursor.messageId.peer.string) { return nil }
            case .chatCursor:
                if let cursor = chatCursor(index), hidden.contains(cursor.peer.string) { return nil }
            case .messageLink:
                if case let .channelId(id)? = messageLink(index)?.target,
                   hidden.contains(TelegramReadPeerID(namespace: 2, id: id).string) { return nil }
            case .peerIds:
                if let ids = peerIds(index) {
                    visible[index] = .list(ids.filter { !hidden.contains($0.string) }.map { .string($0.string) })
                }
            case .messageIds, .nonemptyMessageIds:
                if let ids = messageIds(index) {
                    let filtered = ids.filter { !hidden.contains($0.peer.string) }
                    if filtered.isEmpty && parameter.kind == .nonemptyMessageIds { return nil }
                    visible[index] = .list(filtered.map { .string($0.string) })
                }
            default:
                break
            }
        }
        return Self(parameters, visible)
    }

    public static let mediaFilters: Set<String> = [
        "media", "photos", "videos", "files", "music", "links",
        "voice", "roundVideos", "voiceOrVideo", "gifs", "polls", "pinned", "liveLocations"
    ]
    public static let searchFilters: Set<String> = mediaFilters.union(["all"])
    public static let searchScopes: Set<String> = ["everywhere", "channels", "groups", "private", "bots", "posts"]
    public static let chatFilters: Set<String> = [
        "all", "archived", "unread", "muted", "unmuted",
        "bots", "users", "contacts", "nonContacts", "groups", "channels", "folder"
    ]
    public static let memberFilters: Set<String> = ["recent", "admins", "contacts", "bots", "restricted", "banned"]
    public static let callScopes: Set<String> = ["all", "missed"]
    public static let emojiCategoryKinds: Set<String> = ["emoji", "status", "avatar", "stickers"]
    public static let giftFilters: Set<String> = ["all", "unlimited", "limited", "unique", "displayed", "hidden"]
    public static let giftSorts: Set<String> = ["date", "value"]
    public static let eventFilters: Set<String> = TelegramEventFilter.messageFilters
    public static let callEventScopes: Set<String> = TelegramEventFilter.callScopes
    public static let translationTones: Set<String> = ["neutral", "formal", "casual"]
    public static let windowDirections: Set<String> = ["around", "earlier", "later"]
    public static let starsDirections: Set<String> = ["all", "incoming", "outgoing"]

    private static func valid(_ value: Value, as kind: TelegramReadParameter.Kind) -> Bool {
        switch (kind, value) {
        case (.bool, .bool), (.integer, .int):
            return true
        case let (.count, .int(value)):
            return (1...200).contains(value)
        case let (.starsCount, .int(value)):
            return (1...50).contains(value)
        case let (.offset, .int(value)):
            return (0...100_000).contains(value)
        case let (.int32, .int(value)):
            return Int32(exactly: value) != nil
        case let (.tzOffset, .int(value)):
            return (-43_200...50_400).contains(value)
        case let (.analyticsMaxMessages, .int(value)):
            return (1...5_000).contains(value)
        case let (.topWordsLimit, .int(value)):
            return (1...50).contains(value)
        case let (.contextWindow, .int(value)):
            return (0...50).contains(value)
        case let (.threadDepth, .int(value)):
            return (1...8).contains(value)
        case let (.scheduleTimestamp, .int(value)):
            return Int32(exactly: value) != nil && value > 0
        case let (.muteDuration, .int(value)):
            return value == 0 || (60...31_536_000).contains(value)
        case let (.string, .string(value)):
            return value.utf8.count <= 1024 && !value.utf8.contains(0)
        case let (.writeText, .string(value)):
            return !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && value.utf8.count <= 4096 && !value.utf8.contains(0)
        case let (.draftText, .string(value)):
            return value.utf8.count <= 4096 && !value.utf8.contains(0)
        case let (.pollQuestion, .string(value)):
            return !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && value.utf8.count <= 255 && !value.utf8.contains(0)
        case let (.pollOptions, .list(values)):
            return (2...10).contains(values.count) && values.allSatisfy { item in
                guard case let .string(text) = item else { return false }
                return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && text.utf8.count <= 100 && !text.utf8.contains(0)
            }
        case let (.cursor, .string(value)):
            return (1...128).contains(value.utf8.count) && value.utf8.allSatisfy { (33...126).contains($0) }
        case let (.messageCursor, .string(value)):
            return TelegramReadMessageCursor(value) != nil
        case let (.chatCursor, .string(value)):
            return TelegramReadChatCursor(value) != nil
        case let (.packName, .string(value)):
            return (1...64).contains(value.utf8.count) && value.utf8.allSatisfy {
                (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 95
            }
        case let (.int64, .string(value)):
            return value.utf8.count <= 20 && Int64(value).map { String($0) == value } == true
        case let (.peerId, .string(value)):
            return TelegramReadPeerID(value) != nil
        case let (.messageId, .string(value)):
            return TelegramReadMessageID(value) != nil
        case let (.mediaId, .string(value)):
            return TelegramReadMediaID(value) != nil
        case let (.dayDate, .string(value)):
            return TelegramReadDayDate(value) != nil
        case let (.chatFolder, .string(value)):
            return value == "root" || value == "archive"
        case let (.stickerNamespace, .string(value)), let (.packNamespace, .string(value)):
            return ["stickers", "masks", "emoji"].contains(value)
        case let (.stickerScope, .string(value)):
            return ["installed", "remote", "all"].contains(value)
        case let (.mediaFilter, .string(value)):
            return mediaFilters.contains(value)
        case let (.searchFilter, .string(value)):
            return searchFilters.contains(value)
        case let (.searchScope, .string(value)):
            return searchScopes.contains(value)
        case let (.chatFilter, .string(value)):
            return chatFilters.contains(value)
        case let (.memberFilter, .string(value)):
            return memberFilters.contains(value)
        case let (.callScope, .string(value)):
            return callScopes.contains(value)
        case let (.emojiCategoryKind, .string(value)):
            return emojiCategoryKinds.contains(value)
        case let (.giftFilter, .string(value)):
            return giftFilters.contains(value)
        case let (.giftSort, .string(value)):
            return giftSorts.contains(value)
        case let (.eventFilter, .string(value)):
            return eventFilters.contains(value)
        case let (.callEventScope, .string(value)):
            return callEventScopes.contains(value)
        case let (.translationTone, .string(value)):
            return translationTones.contains(value)
        case let (.windowDirection, .string(value)):
            return windowDirections.contains(value)
        case let (.starsDirection, .string(value)):
            return starsDirections.contains(value)
        case let (.reactionKey, .string(value)):
            return validReactionKey(value)
        case let (.messageLink, .string(value)):
            return TelegramReadMessageLink(value) != nil
        case let (.strings, .list(values)):
            return values.count <= 200 && values.allSatisfy { valid($0, as: .string) }
        case let (.int64s, .list(values)):
            return values.count <= 200 && values.allSatisfy { valid($0, as: .int64) }
        case let (.peerIds, .list(values)):
            return values.count <= 200 && values.allSatisfy { valid($0, as: .peerId) }
        case let (.messageIds, .list(values)):
            return values.count <= 200 && values.allSatisfy { valid($0, as: .messageId) }
        case let (.nonemptyMessageIds, .list(values)):
            return !values.isEmpty && valid(.list(values), as: .messageIds)
        default:
            return false
        }
    }

    private static func validReactionKey(_ value: String) -> Bool {
        guard (1...64).contains(value.utf8.count), !value.utf8.contains(0) else { return false }
        if value == "stars" { return true }
        if value.hasPrefix("custom:") {
            let raw = String(value.dropFirst(7))
            return raw.utf8.count <= 20 && Int64(raw).map { String($0) == raw } == true
        }
        return !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

public struct TelegramReadPeerID: Equatable, Hashable {
    public let namespace: Int32
    public let id: Int64

    public init?(_ string: String) {
        guard string.utf8.count <= 32 else { return nil }
        let parts = string.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0] == "peer", let namespace = Int32(parts[1]),
              let id = Int64(parts[2]), (0...2).contains(namespace), (1...0x00ff_ffff_ffff_ffff).contains(id),
              parts[1] == String(namespace), parts[2] == String(id) else { return nil }
        self.namespace = namespace
        self.id = id
    }

    public init(namespace: Int32, id: Int64) {
        self.namespace = namespace
        self.id = id
    }

    public var string: String { "peer:\(namespace):\(id)" }
}

public struct TelegramReadMessageID: Equatable, Hashable {
    public let peer: TelegramReadPeerID
    public let namespace: Int32
    public let id: Int32

    public init?(_ string: String) {
        guard string.utf8.count <= 54 else { return nil }
        let parts = string.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 5, parts[0] == "message",
              let peer = TelegramReadPeerID("peer:\(parts[1]):\(parts[2])"),
              let namespace = Int32(parts[3]), (0...10).contains(namespace), namespace != 2,
              let id = Int32(parts[4]), id > 0, parts[3] == String(namespace), parts[4] == String(id) else { return nil }
        self.peer = peer
        self.namespace = namespace
        self.id = id
    }

    public init(peer: TelegramReadPeerID, namespace: Int32, id: Int32) {
        self.peer = peer
        self.namespace = namespace
        self.id = id
    }

    public var string: String { "message:\(peer.namespace):\(peer.id):\(namespace):\(id)" }
}

public struct TelegramReadMediaID: Equatable, Hashable {
    public let namespace: Int32
    public let id: Int64

    public init?(_ string: String) {
        guard string.utf8.count <= 36 else { return nil }
        let parts = string.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0] == "media", let namespace = Int32(parts[1]),
              (0...15).contains(namespace), namespace != 9, namespace != 10,
              let id = Int64(parts[2]), id != 0, parts[1] == String(namespace), parts[2] == String(id) else { return nil }
        self.namespace = namespace
        self.id = id
    }

    public var string: String { "media:\(namespace):\(id)" }
}

public struct TelegramReadDayDate: Equatable, Hashable {
    public let year: Int
    public let month: Int
    public let day: Int
    public let string: String

    public init?(_ string: String) {
        guard string.utf8.count == 10 else { return nil }
        let parts = string.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]),
              (1970...2099).contains(year), (1...12).contains(month) else { return nil }
        let maxDay = Self.daysInMonth(year: year, month: month)
        guard (1...maxDay).contains(day) else { return nil }
        self.year = year
        self.month = month
        self.day = day
        self.string = string
    }

    public func timestampRange(tzOffset: Int32 = 0) -> (from: Int32, to: Int32)? {
        let days = Self.daysSinceEpoch(year: year, month: month, day: day)
        let start64 = Int64(days) * 86_400 - Int64(tzOffset)
        let end64 = start64 + 86_399
        guard let from = Int32(exactly: start64), let to = Int32(exactly: end64) else { return nil }
        return (from, to)
    }

    private static func daysInMonth(year: Int, month: Int) -> Int {
        switch month {
        case 1, 3, 5, 7, 8, 10, 12: return 31
        case 4, 6, 9, 11: return 30
        case 2: return ((year % 4 == 0 && year % 100 != 0) || year % 400 == 0) ? 29 : 28
        default: return 0
        }
    }

    private static func daysSinceEpoch(year: Int, month: Int, day: Int) -> Int {
        let y = year - (month <= 2 ? 1 : 0)
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let doy = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146_097 + doe - 719_468
    }
}

public struct TelegramReadMessageCursor: Equatable, Hashable {
    public let messageId: TelegramReadMessageID
    public let timestamp: Int32

    public init(messageId: TelegramReadMessageID, timestamp: Int32) {
        self.messageId = messageId
        self.timestamp = timestamp
    }

    public init?(_ string: String) {
        guard string.utf8.count <= 80 else { return nil }
        let parts = string.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 6, parts[0] == "m",
              let msg = TelegramReadMessageID("message:\(parts[1]):\(parts[2]):\(parts[3]):\(parts[4])"),
              let timestamp = Int32(parts[5]), parts[5] == String(timestamp), timestamp >= 0 else { return nil }
        self.messageId = msg
        self.timestamp = timestamp
    }

    public var string: String {
        "m:\(messageId.peer.namespace):\(messageId.peer.id):\(messageId.namespace):\(messageId.id):\(timestamp)"
    }
}

public struct TelegramReadChatCursor: Equatable, Hashable {
    public let peer: TelegramReadPeerID
    public let pinIndex: Int32?
    public let messageNamespace: Int32
    public let messageId: Int32
    public let timestamp: Int32

    public init(peer: TelegramReadPeerID, pinIndex: Int32?, messageNamespace: Int32, messageId: Int32, timestamp: Int32) {
        self.peer = peer
        self.pinIndex = pinIndex
        self.messageNamespace = messageNamespace
        self.messageId = messageId
        self.timestamp = timestamp
    }

    public init?(_ string: String) {
        guard string.utf8.count <= 96 else { return nil }
        let parts = string.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 7, parts[0] == "c",
              let peer = TelegramReadPeerID("peer:\(parts[1]):\(parts[2])"),
              let rawPin = Int32(parts[3]), parts[3] == String(rawPin), (-1...10_000).contains(rawPin),
              let msgNs = Int32(parts[4]), parts[4] == String(msgNs), (0...10).contains(msgNs), msgNs != 2,
              let msgId = Int32(parts[5]), parts[5] == String(msgId), msgId >= 0,
              let timestamp = Int32(parts[6]), parts[6] == String(timestamp), timestamp >= 0 else { return nil }
        self.peer = peer
        self.pinIndex = rawPin >= 0 ? rawPin : nil
        self.messageNamespace = msgNs
        self.messageId = msgId
        self.timestamp = timestamp
    }

    public var string: String {
        "c:\(peer.namespace):\(peer.id):\(pinIndex ?? -1):\(messageNamespace):\(messageId):\(timestamp)"
    }
}

public struct TelegramReadMessageLink: Equatable, Hashable {
    public enum Target: Equatable, Hashable {
        case username(String)
        case channelId(Int64)
    }

    public let target: Target
    public let messageId: Int32
    public let threadId: Int32?

    public init?(_ raw: String) {
        guard (6...256).contains(raw.utf8.count), !raw.utf8.contains(0) else { return nil }
        var body = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard body == raw else { return nil }
        for prefix in ["https://", "http://"] {
            if body.lowercased().hasPrefix(prefix) {
                body = String(body.dropFirst(prefix.count))
                break
            }
        }
        var hostMatched = false
        for host in ["t.me/", "telegram.me/", "www.t.me/"] {
            if body.lowercased().hasPrefix(host) {
                body = String(body.dropFirst(host.count))
                hostMatched = true
                break
            }
        }
        guard hostMatched else { return nil }
        let pathPart = body.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)[0]
        let segments = pathPart.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        if segments.first == "c" {
            guard segments.count == 3 || segments.count == 4,
                  let channelId = Int64(segments[1]), channelId > 0, String(channelId) == segments[1] else { return nil }
            if segments.count == 3 {
                guard let msgId = Int32(segments[2]), msgId > 0, String(msgId) == segments[2] else { return nil }
                self.target = .channelId(channelId)
                self.messageId = msgId
                self.threadId = nil
            } else {
                guard let thread = Int32(segments[2]), thread > 0, String(thread) == segments[2],
                      let msgId = Int32(segments[3]), msgId > 0, String(msgId) == segments[3] else { return nil }
                self.target = .channelId(channelId)
                self.messageId = msgId
                self.threadId = thread
            }
            return
        }
        guard segments.count == 2 || segments.count == 3 else { return nil }
        let username = segments[0]
        guard (3...64).contains(username.utf8.count), username.utf8.allSatisfy({
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 95
        }) else { return nil }
        if segments.count == 2 {
            guard let msgId = Int32(segments[1]), msgId > 0, String(msgId) == segments[1] else { return nil }
            self.target = .username(username)
            self.messageId = msgId
            self.threadId = nil
        } else {
            guard let thread = Int32(segments[1]), thread > 0, String(thread) == segments[1],
                  let msgId = Int32(segments[2]), msgId > 0, String(msgId) == segments[2] else { return nil }
            self.target = .username(username)
            self.messageId = msgId
            self.threadId = thread
        }
    }
}
