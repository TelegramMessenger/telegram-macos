import LoomCore

public struct TelegramReadVisibility: Equatable {
    public static let suspended: Value = ["status": "suspended", "reason": "Hidden Chats is unlocked"]

    public static let invalidated: Value = ["status": "visibilityChanged"]
    public static let cleared: Value = ["status": "visibilityReloading"]

    static func isSentinel(_ value: Value) -> Bool {
        value == suspended || value == invalidated || value == cleared
    }

    public let hiddenPeerIds: Set<String>
    public let isPrivate: Bool

    public init(hiddenPeerIds: Set<String>, isPrivate: Bool) {
        self.hiddenPeerIds = hiddenPeerIds
        self.isPrivate = isPrivate
    }

    public var scopeKey: String {
        if isPrivate { return "private" }
        if hiddenPeerIds.isEmpty { return "open" }
        return "hidden:" + hiddenPeerIds.sorted().joined(separator: ",")
    }

    public func hidesPeer(_ id: String) -> Bool {
        if id.hasPrefix("peer:3:") { return true }
        return hiddenPeerIds.contains(id)
    }

    public func filterEventPayload(_ payload: Value, kind: TelegramEventKind) -> Value? {
        if isPrivate { return nil }
        guard let result = filter(payload) else { return nil }
        if kind == .chatListChange && !hiddenPeerIds.isEmpty {
            return replacingField("unreadSummary", in: result)
        }
        return result
    }

    public func start(_ source: TelegramReadSource, arguments: TelegramReadArguments,
                      emit: @escaping (Value) -> Void, complete: @escaping () -> Void,
                      read: (TelegramReadArguments, @escaping (Value) -> Void, @escaping () -> Void) -> () -> Void) -> () -> Void {
        if isPrivate {
            emit(Self.suspended)
            return {}
        }
        if hiddenPeerIds.isEmpty {
            return read(arguments, emit, complete)
        }
        guard let visible = arguments.excludingHiddenPeers(hiddenPeerIds, parameters: source.parameters),
              canRead(source, arguments: visible) else {
            emit(source == .chatsLastMessages ? .list([]) : .null)
            if !source.isLive { complete() }
            return {}
        }
        return read(visible, { value in
            emit(self.filtered(value, source: source, arguments: visible))
        }, complete)
    }

    private func canRead(_ source: TelegramReadSource, arguments: TelegramReadArguments) -> Bool {
        switch source {
        case .messagesSearchCount:
            return arguments.peerId(0) != nil
        case .searchCount:
            return arguments.peerId(2) != nil
        case .profileFindChannel:
            return arguments.int64(0).map {
                !hiddenPeerIds.contains(TelegramReadPeerID(namespace: 2, id: $0).string)
            } ?? false
        case .chatsFolderUpdates, .chatsUnreadSummary, .messagesHasSavedPeers, .messagesSavedPeersCount,
             .messagesRecentHashtags, .savedMessagesTagCounts, .storiesUploadEvents, .storiesPendingUploads:
            return false
        default:
            return true
        }
    }

    private func hidesIdentifier(_ id: String) -> Bool {
        switch id.utf8.first {
        case UInt8(ascii: "p"):
            return id.hasPrefix("peer:") && hidesPeer(id)
        case UInt8(ascii: "m"):
            if id.hasPrefix("message:"), let message = TelegramReadMessageID(id) {
                return message.namespace == 2 || hidesPeer(message.peer.string)
            }
            if id.hasPrefix("m:"), let cursor = TelegramReadMessageCursor(id) {
                return hiddenPeerIds.contains(cursor.messageId.peer.string)
            }
        case UInt8(ascii: "c"):
            if id.hasPrefix("c:"), let cursor = TelegramReadChatCursor(id) {
                return hiddenPeerIds.contains(cursor.peer.string)
            }
        case UInt8(ascii: "s"):
            if id.hasPrefix("story:"), let peerEnd = id.dropFirst(6).lastIndex(of: ":") {
                return hiddenPeerIds.contains("peer:" + id.dropFirst(6)[..<peerEnd])
            }
        default:
            break
        }
        return false
    }

    private enum Redaction {
        case unchanged
        case remove
        case replace(Value)

        func apply(to output: inout [Value]?, original: [Value], index: Int, keepField: Bool) {
            if case .unchanged = self {
                output?.append(original[index])
                return
            }
            if output == nil { output = Array(original.prefix(index)) }
            if case let .replace(value) = self {
                output?.append(value)
            } else if keepField {
                output?.append(.null)
            }
        }
    }

    private func filter(_ value: Value) -> Value? {
        switch redaction(of: value) {
        case .unchanged: return value
        case .remove: return nil
        case let .replace(result): return result
        }
    }

    private func redaction(of value: Value) -> Redaction {
        switch value {
        case let .string(id):
            return hidesIdentifier(id) ? .remove : .unchanged
        case let .list(items):
            var result: [Value]?
            for (index, item) in items.enumerated() {
                redaction(of: item).apply(to: &result, original: items, index: index, keepField: false)
            }
            if let result { return .replace(.list(result)) }
        case let .record(record):
            var keys: [String]?
            var values: [Value]?
            for (index, key) in record.keys.enumerated() {
                if hidesIdentifier(key) {
                    if keys == nil { keys = Array(record.keys.prefix(index)) }
                    if values == nil { values = Array(record.values.prefix(index)) }
                    continue
                }
                keys?.append(key)
                let item = record.values[index]
                let result = redaction(of: item)
                if case .remove = result {
                    if case .string = item, key == "id" || key == "peerId" || key == "messageId" { return .remove }
                    if case .record = item, key == "peer" || key == "fromPeer" { return .remove }
                }
                result.apply(to: &values, original: record.values, index: index, keepField: true)
            }
            if let values {
                let shape = keys.map { LoomShape.of(sorted: $0) } ?? record.shape
                return .replace(.record(LoomRecord(shape: shape, values: values)))
            }
        default:
            break
        }
        return .unchanged
    }

    private func filtered(_ value: Value, source: TelegramReadSource, arguments: TelegramReadArguments) -> Value {
        guard let result = filter(value) else {
            if source == .profileResolveUsername { return ["status": "ready", "peer": .null] }
            return .null
        }
        switch source {
        case .messagesSearchHashtag,
             .messagesSearch where arguments.peerId(0) == nil,
             .searchMessages where arguments.peerId(2) == nil,
             .searchHashtag where arguments.peerId(1) == nil:
            return replacingField("totalCount", in: result)
        case .profileCommonChats, .giftsPeer:
            return replacingField("count", in: result)
        case .profileSimilarity:
            return replacingField("commonChatCount", in: result)
        case .searchRanked:
            return replacingField("totalScanned", in: result)
        case .profileInfo:
            return replacingField("commonGroupCount", in: result)
        case .savedMessagesTags:
            guard case let .list(tags) = result else { return result }
            return .list(tags.map { replacingField("count", in: $0) })
        default:
            return result
        }
    }

    private func replacingField(_ key: String, in value: Value) -> Value {
        guard case var .record(fields) = value else { return value }
        fields[key] = .null
        return .record(fields)
    }
}
