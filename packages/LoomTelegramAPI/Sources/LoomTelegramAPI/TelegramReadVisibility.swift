import LoomCore

public struct TelegramReadVisibility: Equatable {
    public static let suspended: Value = ["status": "suspended", "reason": "Hidden Chats is unlocked"]

    public static let invalidated: Value = ["status": "visibilityChanged"]
    public static let cleared: Value = ["status": "visibilityReloading"]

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
        if id.hasPrefix("peer:") { return hidesPeer(id) }
        if id.hasPrefix("message:"), let message = TelegramReadMessageID(id) {
            return message.namespace == 2 || hidesPeer(message.peer.string)
        }
        if id.hasPrefix("m:"), let cursor = TelegramReadMessageCursor(id) {
            return hiddenPeerIds.contains(cursor.messageId.peer.string)
        }
        if id.hasPrefix("c:"), let cursor = TelegramReadChatCursor(id) {
            return hiddenPeerIds.contains(cursor.peer.string)
        }
        if id.hasPrefix("story:"), let peerEnd = id.dropFirst(6).lastIndex(of: ":") {
            return hiddenPeerIds.contains("peer:" + id.dropFirst(6)[..<peerEnd])
        }
        return false
    }

    private func hidesIdentity(_ record: LoomRecord) -> Bool {
        for key in ["id", "peerId", "messageId"] {
            if let id = record[key]?.asString, hidesIdentifier(id) { return true }
        }
        for key in ["peer", "fromPeer"] {
            if case let .record(peer)? = record[key], hidesIdentity(peer) { return true }
        }
        return false
    }

    private func filter(_ value: Value) -> Value? {
        switch value {
        case let .string(id):
            return hidesIdentifier(id) ? nil : value
        case let .list(items):
            return .list(items.compactMap(filter))
        case let .record(record):
            guard !hidesIdentity(record) else { return nil }
            return .record(Dictionary(uniqueKeysWithValues: record.compactMap { key, item in
                guard !hidesIdentifier(key) else { return nil }
                return (key, filter(item) ?? .null)
            }))
        default:
            return value
        }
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
