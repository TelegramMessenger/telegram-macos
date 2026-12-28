import Foundation
import LoomCore
import TelegramRust

public struct TelegramReadParameter {
    public enum Kind: String, CaseIterable {
        case string, bool, integer, count, offset, int32, int64, peerId, messageId, mediaId
        case chatFolder, stickerNamespace, packNamespace, packName, stickerScope
        case dayDate, tzOffset, cursor, messageCursor, chatCursor, mediaFilter, searchFilter, searchScope, chatFilter
        case memberFilter, callScope, emojiCategoryKind, giftFilter, giftSort, reactionKey, messageLink
        case eventFilter, callEventScope, translationTone, windowDirection, starsDirection, starsCount
        case writeText, draftText, pollQuestion, pollOptions, scheduleTimestamp, muteDuration
        case analyticsMaxMessages, topWordsLimit, contextWindow, threadDepth
        case strings, int64s, peerIds, messageIds, nonemptyMessageIds

        private static let codes: [Kind: UInt8] = Dictionary(uniqueKeysWithValues: allCases.enumerated().map { ($1, UInt8($0)) })
        var rustCode: UInt8 { Self.codes[self] ?? 255 }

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

    private init(validated values: [Value]) {
        self.values = values
    }

    init?(_ parameters: [TelegramReadParameter], _ values: [Value]) {
        guard values.count <= parameters.count else { return nil }
        var req: [UInt8] = []
        req.reserveCapacity(8 + parameters.count * 2 + values.count * 12)
        ScriptArgWire.appendParameters(parameters, to: &req)
        ScriptArgWire.appendValues(values, to: &req)
        var out: [UInt8] = [0]
        guard telegram_script_arguments_check(0, req, req.count, &out, 1) == TELEGRAM_RUST_DONE, out[0] == 1 else { return nil }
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
        var req: [UInt8] = []
        req.reserveCapacity(12 + hidden.count * 16 + parameters.count * 2 + values.count * 12)
        ScriptArgWire.appendUInt32(UInt32(hidden.count), to: &req)
        for id in hidden { ScriptArgWire.appendString(id, to: &req) }
        ScriptArgWire.appendParameters(parameters, to: &req)
        ScriptArgWire.appendValues(values, to: &req)
        guard let raw = telegram_script_arguments_without_hidden(0, req, req.count).bytes, !raw.isEmpty, raw[0] == 1 else {
            return nil
        }
        var at = 1
        guard let patchCount = ScriptArgWire.readUInt32(raw, at: &at) else { return nil }
        var visible = values
        for _ in 0 ..< patchCount {
            guard let index = ScriptArgWire.readUInt32(raw, at: &at),
                  let count = ScriptArgWire.readUInt32(raw, at: &at),
                  index < visible.count else { return nil }
            var items: [Value] = []
            items.reserveCapacity(count)
            for _ in 0 ..< count {
                guard let text = ScriptArgWire.readString(raw, at: &at) else { return nil }
                items.append(.string(text))
            }
            visible[index] = .list(items)
        }
        return Self(validated: visible)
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
}

private enum ScriptArgWire {
    static func appendUInt32(_ value: UInt32, to bytes: inout [UInt8]) {
        bytes.append(UInt8(truncatingIfNeeded: value))
        bytes.append(UInt8(truncatingIfNeeded: value >> 8))
        bytes.append(UInt8(truncatingIfNeeded: value >> 16))
        bytes.append(UInt8(truncatingIfNeeded: value >> 24))
    }

    static func appendInt64(_ value: Int64, to bytes: inout [UInt8]) {
        let bits = UInt64(bitPattern: value)
        appendUInt32(UInt32(truncatingIfNeeded: bits), to: &bytes)
        appendUInt32(UInt32(truncatingIfNeeded: bits >> 32), to: &bytes)
    }

    static func appendString(_ value: String, to bytes: inout [UInt8]) {
        appendUInt32(UInt32(value.utf8.count), to: &bytes)
        bytes.append(contentsOf: value.utf8)
    }

    static func appendParameters(_ parameters: [TelegramReadParameter], to bytes: inout [UInt8]) {
        appendUInt32(UInt32(parameters.count), to: &bytes)
        for parameter in parameters {
            bytes.append(parameter.kind.rustCode)
            bytes.append((parameter.omittable ? 1 : 0) | (parameter.nullable ? 2 : 0))
        }
    }

    static func appendValues(_ values: [Value], to bytes: inout [UInt8]) {
        appendUInt32(UInt32(values.count), to: &bytes)
        for value in values { appendValue(value, to: &bytes) }
    }

    private static func appendValue(_ value: Value, to bytes: inout [UInt8]) {
        switch value {
        case .null:
            bytes.append(0)
        case let .bool(flag):
            bytes.append(1)
            bytes.append(flag ? 1 : 0)
        case let .int(number):
            bytes.append(2)
            appendInt64(Int64(number), to: &bytes)
        case let .string(text):
            bytes.append(3)
            appendString(text, to: &bytes)
        case let .list(items):
            bytes.append(4)
            appendValues(items, to: &bytes)
        default:
            bytes.append(5)
        }
    }

    static func readUInt32(_ bytes: [UInt8], at index: inout Int) -> Int? {
        guard index + 4 <= bytes.count else { return nil }
        let v = UInt32(bytes[index]) | (UInt32(bytes[index + 1]) << 8) | (UInt32(bytes[index + 2]) << 16) | (UInt32(bytes[index + 3]) << 24)
        index += 4
        return Int(v)
    }

    static func readInt32(_ bytes: [UInt8], at index: Int) -> Int32 {
        Int32(bitPattern: UInt32(bytes[index]) | (UInt32(bytes[index + 1]) << 8) | (UInt32(bytes[index + 2]) << 16) | (UInt32(bytes[index + 3]) << 24))
    }

    static func readInt64(_ bytes: [UInt8], at index: Int) -> Int64 {
        let lo = UInt64(bytes[index]) | (UInt64(bytes[index + 1]) << 8) | (UInt64(bytes[index + 2]) << 16) | (UInt64(bytes[index + 3]) << 24)
        let hi = UInt64(bytes[index + 4]) | (UInt64(bytes[index + 5]) << 8) | (UInt64(bytes[index + 6]) << 16) | (UInt64(bytes[index + 7]) << 24)
        return Int64(bitPattern: lo | (hi << 32))
    }

    static func readString(_ bytes: [UInt8], at index: inout Int) -> String? {
        guard let len = readUInt32(bytes, at: &index), index + len <= bytes.count else { return nil }
        let end = index + len
        let text = String(decoding: bytes[index ..< end], as: UTF8.self)
        index = end
        return text
    }

    static func parse(_ op: UInt64, _ string: String, size: Int) -> [UInt8]? {
        guard !string.isEmpty else { return nil }
        let utf8 = Array(string.utf8)
        var out = [UInt8](repeating: 0, count: size)
        guard telegram_script_arguments_parse(op, utf8, utf8.count, &out, size) == TELEGRAM_RUST_DONE, out[0] == 1 else {
            return nil
        }
        return out
    }
}

public struct TelegramReadPeerID: Equatable, Hashable {
    public let namespace: Int32
    public let id: Int64

    public init?(_ string: String) {
        guard let out = ScriptArgWire.parse(0, string, size: 13) else { return nil }
        self.namespace = ScriptArgWire.readInt32(out, at: 1)
        self.id = ScriptArgWire.readInt64(out, at: 5)
    }

    public init?(validatingNamespace namespace: Int32, id: Int64) {
        guard (0...2).contains(namespace), (1...0x00ff_ffff_ffff_ffff).contains(id) else { return nil }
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
        guard let out = ScriptArgWire.parse(1, string, size: 21) else { return nil }
        self.peer = TelegramReadPeerID(namespace: ScriptArgWire.readInt32(out, at: 1), id: ScriptArgWire.readInt64(out, at: 5))
        self.namespace = ScriptArgWire.readInt32(out, at: 13)
        self.id = ScriptArgWire.readInt32(out, at: 17)
    }

    public init?(validatingPeerNamespace peerNamespace: Int32, peerId: Int64, namespace: Int32, id: Int32) {
        guard let peer = TelegramReadPeerID(validatingNamespace: peerNamespace, id: peerId),
              namespace != 2, (0...10).contains(namespace), id > 0 else { return nil }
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
        guard let out = ScriptArgWire.parse(2, string, size: 13) else { return nil }
        self.namespace = ScriptArgWire.readInt32(out, at: 1)
        self.id = ScriptArgWire.readInt64(out, at: 5)
    }

    public init?(validatingNamespace namespace: Int32, id: Int64) {
        guard (0...15).contains(namespace), namespace != 9, namespace != 10, id != 0 else { return nil }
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
        guard let out = ScriptArgWire.parse(3, string, size: 25) else { return nil }
        self.year = Int(ScriptArgWire.readInt64(out, at: 1))
        self.month = Int(ScriptArgWire.readInt64(out, at: 9))
        self.day = Int(ScriptArgWire.readInt64(out, at: 17))
        self.string = string
    }

    public func timestampRange(tzOffset: Int32 = 0) -> (from: Int32, to: Int32)? {
        let days = Self.daysSinceEpoch(year: year, month: month, day: day)
        let start64 = Int64(days) * 86_400 - Int64(tzOffset)
        let end64 = start64 + 86_399
        guard let from = Int32(exactly: start64), let to = Int32(exactly: end64) else { return nil }
        return (from, to)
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
        guard let out = ScriptArgWire.parse(4, string, size: 25) else { return nil }
        let peer = TelegramReadPeerID(namespace: ScriptArgWire.readInt32(out, at: 1), id: ScriptArgWire.readInt64(out, at: 5))
        let message = TelegramReadMessageID(peer: peer, namespace: ScriptArgWire.readInt32(out, at: 13), id: ScriptArgWire.readInt32(out, at: 17))
        self.init(messageId: message, timestamp: ScriptArgWire.readInt32(out, at: 21))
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
        guard let out = ScriptArgWire.parse(5, string, size: 30) else { return nil }
        let peer = TelegramReadPeerID(namespace: ScriptArgWire.readInt32(out, at: 1), id: ScriptArgWire.readInt64(out, at: 5))
        let pin: Int32? = out[13] != 0 ? ScriptArgWire.readInt32(out, at: 14) : nil
        self.init(peer: peer, pinIndex: pin, messageNamespace: ScriptArgWire.readInt32(out, at: 18),
                  messageId: ScriptArgWire.readInt32(out, at: 22), timestamp: ScriptArgWire.readInt32(out, at: 26))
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
        guard let out = ScriptArgWire.parse(6, raw, size: 80) else { return nil }
        self.messageId = ScriptArgWire.readInt32(out, at: 2)
        self.threadId = out[6] != 0 ? ScriptArgWire.readInt32(out, at: 7) : nil
        if out[1] == 0 {
            var at = 11
            guard let name = ScriptArgWire.readString(out, at: &at) else { return nil }
            self.target = .username(name)
        } else {
            self.target = .channelId(ScriptArgWire.readInt64(out, at: 11))
        }
    }
}
