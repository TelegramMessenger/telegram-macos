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
            default: return choiceSet?.sorted() ?? []
            }
        }

        var choiceSet: Set<String>? {
            switch self {
            case .chatFolder, .stickerNamespace, .packNamespace, .stickerScope: return Set(choices)
            case .mediaFilter: return TelegramReadArguments.mediaFilters
            case .searchFilter: return TelegramReadArguments.searchFilters
            case .searchScope: return TelegramReadArguments.searchScopes
            case .chatFilter: return TelegramReadArguments.chatFilters
            case .memberFilter: return TelegramReadArguments.memberFilters
            case .callScope: return TelegramReadArguments.callScopes
            case .emojiCategoryKind: return TelegramReadArguments.emojiCategoryKinds
            case .giftFilter: return TelegramReadArguments.giftFilters
            case .giftSort: return TelegramReadArguments.giftSorts
            case .eventFilter: return TelegramReadArguments.eventFilters
            case .callEventScope: return TelegramReadArguments.callEventScopes
            case .translationTone: return TelegramReadArguments.translationTones
            case .windowDirection: return TelegramReadArguments.windowDirections
            case .starsDirection: return TelegramReadArguments.starsDirections
            default: return nil
            }
        }

        var intRange: ClosedRange<Int>? {
            switch self {
            case .count: return 1...200
            case .starsCount: return 1...50
            case .offset: return 0...100_000
            case .tzOffset: return -43_200...50_400
            case .analyticsMaxMessages: return 1...5_000
            case .topWordsLimit: return 1...50
            case .contextWindow: return 0...50
            case .threadDepth: return 1...8
            default: return nil
            }
        }

        public var typeName: String {
            switch self {
            case .string, .writeText, .draftText, .pollQuestion: return "string"
            case .bool: return "bool"
            case .integer: return "int"
            case .int32: return "int32"
            case .int64: return "int64 (decimal string)"
            case .scheduleTimestamp: return "int (Unix time)"
            case .muteDuration: return "int (seconds)"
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
            case .count, .starsCount, .offset, .tzOffset, .analyticsMaxMessages, .topWordsLimit, .contextWindow, .threadDepth:
                return intRange.map { "int (\($0.lowerBound)…\($0.upperBound))" } ?? "int"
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

    public init?(validating source: TelegramReadSource, values: [Value]) {
        self.init(source.parameters, values)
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
        if let range = kind.intRange {
            guard case let .int(number) = value else { return false }
            return range.contains(number)
        }
        if let allowed = kind.choiceSet {
            guard case let .string(text) = value else { return false }
            return allowed.contains(text)
        }
        switch (kind, value) {
        case (.bool, .bool), (.integer, .int):
            return true
        case let (.int32, .int(value)):
            return Int32(exactly: value) != nil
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

private enum TelegramReadIDBounds {
    static let maxPeerNamespace: Int32 = 2
    static let peerIds: ClosedRange<Int64> = 1...0x00ff_ffff_ffff_ffff

    static func allowsMessageNamespace(_ namespace: Int32) -> Bool {
        namespace != 2 && (0...10).contains(namespace)
    }

    static func allowsMediaNamespace(_ namespace: Int32) -> Bool {
        (0...15).contains(namespace) && namespace != 9 && namespace != 10
    }
}

private struct TelegramReadIDFields {
    private var bytes: String.UTF8View.Iterator

    init?(_ string: String, prefix: String, limit: Int) {
        guard string.utf8.count <= limit else { return nil }
        bytes = string.utf8.makeIterator()
        for byte in prefix.utf8 where bytes.next() != byte { return nil }
    }

    mutating func number<T: FixedWidthInteger>(_ type: T.Type, last: Bool = false) -> T? {
        let zero = UInt8(ascii: "0")
        let nine = UInt8(ascii: "9")
        guard let first = bytes.next(), (zero...nine).contains(first) else { return nil }
        var value = T(first - zero)
        while let byte = bytes.next() {
            if byte == UInt8(ascii: ":") { return last ? nil : value }
            guard first != zero, (zero...nine).contains(byte) else { return nil }
            let (scaled, multiplyOverflow) = value.multipliedReportingOverflow(by: 10)
            let (next, addOverflow) = scaled.addingReportingOverflow(T(byte - zero))
            guard !multiplyOverflow, !addOverflow else { return nil }
            value = next
        }
        return last ? value : nil
    }

    mutating func peer(last: Bool = false) -> TelegramReadPeerID? {
        guard let namespace = number(Int32.self), namespace <= TelegramReadIDBounds.maxPeerNamespace,
              let id = number(Int64.self, last: last), TelegramReadIDBounds.peerIds.contains(id) else { return nil }
        return TelegramReadPeerID(namespace: namespace, id: id)
    }

    mutating func message(last: Bool = false) -> TelegramReadMessageID? {
        guard let peer = peer(), let namespace = number(Int32.self), TelegramReadIDBounds.allowsMessageNamespace(namespace),
              let id = number(Int32.self, last: last), id > 0 else { return nil }
        return TelegramReadMessageID(peer: peer, namespace: namespace, id: id)
    }

    mutating func pin() -> Int32? {
        var probe = bytes
        if probe.next() == UInt8(ascii: "-") {
            guard probe.next() == UInt8(ascii: "1"), probe.next() == UInt8(ascii: ":") else { return nil }
            bytes = probe
            return -1
        }
        guard let index = number(Int32.self), index <= 10_000 else { return nil }
        return index
    }
}

public struct TelegramReadPeerID: Equatable, Hashable {
    public let namespace: Int32
    public let id: Int64

    public init?(_ string: String) {
        guard var fields = TelegramReadIDFields(string, prefix: "peer:", limit: 32),
              let peer = fields.peer(last: true) else { return nil }
        self = peer
    }

    public init?(validatingNamespace namespace: Int32, id: Int64) {
        guard (0...TelegramReadIDBounds.maxPeerNamespace).contains(namespace), TelegramReadIDBounds.peerIds.contains(id) else { return nil }
        self.init(namespace: namespace, id: id)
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
        guard var fields = TelegramReadIDFields(string, prefix: "message:", limit: 54),
              let message = fields.message(last: true) else { return nil }
        self = message
    }

    public init?(validatingPeerNamespace peerNamespace: Int32, peerId: Int64, namespace: Int32, id: Int32) {
        guard let peer = TelegramReadPeerID(validatingNamespace: peerNamespace, id: peerId),
              TelegramReadIDBounds.allowsMessageNamespace(namespace), id > 0 else { return nil }
        self.init(peer: peer, namespace: namespace, id: id)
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
              TelegramReadIDBounds.allowsMediaNamespace(namespace),
              let id = Int64(parts[2]), id != 0, parts[1] == String(namespace), parts[2] == String(id) else { return nil }
        self.namespace = namespace
        self.id = id
    }

    public init?(validatingNamespace namespace: Int32, id: Int64) {
        guard TelegramReadIDBounds.allowsMediaNamespace(namespace), id != 0 else { return nil }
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
        guard var fields = TelegramReadIDFields(string, prefix: "m:", limit: 80),
              let message = fields.message(), let timestamp = fields.number(Int32.self, last: true) else { return nil }
        self.init(messageId: message, timestamp: timestamp)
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
        guard var fields = TelegramReadIDFields(string, prefix: "c:", limit: 96),
              let peer = fields.peer(), let pin = fields.pin(),
              let namespace = fields.number(Int32.self), TelegramReadIDBounds.allowsMessageNamespace(namespace),
              let id = fields.number(Int32.self), let timestamp = fields.number(Int32.self, last: true) else { return nil }
        self.init(peer: peer, pinIndex: pin >= 0 ? pin : nil, messageNamespace: namespace, messageId: id, timestamp: timestamp)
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
        guard (6...256).contains(raw.utf8.count), !raw.utf8.contains(0),
              raw.trimmingCharacters(in: .whitespacesAndNewlines) == raw else { return nil }
        var body = raw
        if let scheme = ["https://", "http://"].first(where: { body.lowercased().hasPrefix($0) }) {
            body = String(body.dropFirst(scheme.count))
        }
        guard let host = ["t.me/", "telegram.me/", "www.t.me/"].first(where: { body.lowercased().hasPrefix($0) }) else { return nil }
        let segments = String(body.dropFirst(host.count)).split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)[0]
            .split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        let head = segments.first == "c" ? 2 : 1
        guard segments.count == head + 1 || segments.count == head + 2 else { return nil }
        if head == 2 {
            guard let channelId = Self.positive(segments[1], Int64.self) else { return nil }
            self.target = .channelId(channelId)
        } else {
            let username = segments[0]
            guard (3...64).contains(username.utf8.count), username.utf8.allSatisfy({
                (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 95
            }) else { return nil }
            self.target = .username(username)
        }
        let ids = segments.dropFirst(head).compactMap { Self.positive($0, Int32.self) }
        guard ids.count == segments.count - head else { return nil }
        self.messageId = ids[ids.count - 1]
        self.threadId = ids.count == 2 ? ids[0] : nil
    }

    private static func positive<T: FixedWidthInteger>(_ text: String, _ type: T.Type) -> T? {
        guard let value = T(text), value > 0, String(value) == text else { return nil }
        return value
    }
}
