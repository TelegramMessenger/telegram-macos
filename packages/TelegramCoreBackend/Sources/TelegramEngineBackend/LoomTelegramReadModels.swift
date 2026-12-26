import Foundation
import InAppSettings
import LoomCore
import LoomTelegramAPI
import PeerDisplayName
import Postbox
import TelegramContext
import TelegramCore
func project(_ value: Bool) -> Value { .bool(value) }
func project(_ value: String) -> Value {
    let limit = 16_384
    if value.utf8.count <= limit { return .string(value) }
    return .string(String(value.prefix(limit)))
}
func project(_ value: Int) -> Value { .int(value) }
func project(_ value: Int32) -> Value { .int(Int(value)) }
func project(_ value: UInt32) -> Value { .int(Int(value)) }
func project(_ value: Int64) -> Value { .string(String(value)) }
func project(_ value: Float) -> Value { project(Double(value)) }
func project(_ value: Double) -> Value { value.isFinite ? .double(value) : .null }
func projectOptional<T>(_ value: T?, _ project: (T) -> Value) -> Value { value.map(project) ?? .null }
func projectList<Items: Sequence>(_ items: Items, _ project: (Items.Element) -> Value) -> Value {
    .list(items.prefix(200).compactMap { item in
        let record = project(item)
        return record.isNull ? nil : record
    })
}
func projectMap<Key, Item>(_ items: [Key: Item], key: (Key) -> String?, value: (Item) -> Value) -> Value {
    var entries: [(String, Item)] = []
    entries.reserveCapacity(items.count)
    for (id, item) in items { if let name = key(id) { entries.append((name, item)) } }
    entries.sort { $0.0 < $1.0 }
    let page = entries.prefix(200), shape = LoomShape.of(sorted: page.map { $0.0 })
    return .record(LoomRecord(shape: shape, values: page.map { value($0.1) }))
}
public func telegramReadPeerKey(_ value: PeerId) -> String { "peer:\(value.namespace._internalGetInt32Value()):\(value.id._internalGetInt64Value())" }
func readPeerId(_ value: PeerId) -> TelegramReadPeerID? {
    TelegramReadPeerID(validatingNamespace: value.namespace._internalGetInt32Value(), id: value.id._internalGetInt64Value())
}
func readMessageId(_ value: MessageId) -> TelegramReadMessageID? {
    TelegramReadMessageID(validatingPeerNamespace: value.peerId.namespace._internalGetInt32Value(),
                          peerId: value.peerId.id._internalGetInt64Value(), namespace: value.namespace, id: value.id)
}
func project(_ value: PeerId) -> Value { readPeerId(value).map { .string($0.string) } ?? .null }
func project(_ value: MessageId) -> Value { readMessageId(value).map { .string($0.string) } ?? .null }
func project(_ value: MediaId) -> Value {
    guard let id = TelegramReadMediaID(validatingNamespace: value.namespace, id: value.id) else { return .null }
    return .string(id.string)
}
private let messageAuthorShape = LoomShape.builder(["avatars", "id", "initials", "kind", "title", "username"])
func project(_ peer: EnginePeer) -> Value { projectPeer(peer, id: project(peer.id)) }
private func projectPeer(_ peer: EnginePeer, id: Value, includeInitials: Bool = false) -> Value {
    guard id != .null else { return .null }
    let kind: String
    switch peer {
    case let .user(user): kind = user.botInfo == nil ? "user" : "bot"
    case .legacyGroup: kind = "group"
    case let .channel(channel): kind = channelKind(channel)
    case .community: kind = "community"
    case .secretChat: return .null
    }
    let title = PeerDisplayRule.named(peer._asPeer(), phone: false)
    let username = projectOptional(peer.addressName, project), images = peer.profileImageRepresentations
    let avatars: Value = images.isEmpty ? .list([]) : projectRepresentations(images)
    if includeInitials {
        let initials = LoomTelegramReadHooks.peerDisplayLetters(peer._asPeer()).joined()
        return messageAuthorShape.make([avatars, id, .string(initials), .string(kind), .string(title), username])
    }
    return TelegramReadRecords.peer(id: id, kind: kind, title: title, username: username, avatars: avatars)
}
private func channelKind(_ channel: TelegramChannel) -> String {
    if case .broadcast = channel.info { return "channel" }
    return "group"
}
func project(_ value: EngineRenderedPeer) -> Value { projectOptional(value.peer, project) }
func peers(_ value: [EnginePeer]) -> Value { projectList(value, project) }
func project(_ entry: MessageHistoryEntry) -> Value {
    var page = MessagePageProjection()
    return page.value(entry)
}
public func project(_ message: Message) -> Value {
    var page = MessagePageProjection()
    return page.value(message, isRead: false)
}
func project(_ message: EngineMessage) -> Value { project(message._asMessage()) }
func projectSearchMessages(_ messages: [Message]) -> Value { projectMessages(messages.prefix(200)) }
func projectMessages(_ messages: ArraySlice<Message>) -> Value {
    var page = MessagePageProjection(), values: [Value] = []
    values.reserveCapacity(messages.count)
    for message in messages {
        let value = page.value(message, isRead: false)
        if value != .null { values.append(value) }
    }
    return .list(values)
}

struct MessagePageProjection {
    private var chat: (id: PeerId, value: Value)?, firstAuthor: (peer: Peer, value: Value)?, otherAuthors: [ObjectIdentifier: (peer: Peer, value: Value)] = [:]
    mutating func value(_ entry: MessageHistoryEntry) -> Value { value(entry.message, isRead: entry.isRead) }
    mutating func value(_ message: Message, id: Value) -> Value { projectMessage(message, id: id, isRead: false, page: &self) }
    mutating func value(_ message: Message, isRead: Bool) -> Value { projectMessage(message, id: project(message.id), isRead: isRead, page: &self) }
    fileprivate mutating func chatValue(_ id: PeerId) -> Value {
        if let chat, chat.id == id { return chat.value }
        let value = project(id)
        chat = (id, value)
        return value
    }
    fileprivate mutating func authorValue(_ peer: Peer, chatId: PeerId, peerId: Value) -> Value {
        if let firstAuthor, firstAuthor.peer === peer { return firstAuthor.value }
        let key = ObjectIdentifier(peer)
        if let cached = otherAuthors[key] { return cached.value }
        let author = EnginePeer(peer), id = peer.id, value = projectPeer(author, id: id == chatId ? peerId : project(id), includeInitials: true)
        if firstAuthor == nil { firstAuthor = (peer, value) } else if otherAuthors.count < 16 {
            if otherAuthors.isEmpty { otherAuthors.reserveCapacity(4) }
            otherAuthors[key] = (peer, value)
        }
        return value
    }
}
private func projectMessage(_ message: Message, id: Value, isRead: Bool, page: inout MessagePageProjection) -> Value {
    guard id != .null else { return .null }
    var editedAt: Int?, replyToMessageId: Value = .null, replyToAuthorId: Value = .null, replyCount = 0, views: Int?, forwards: Int?, reactions: [Value] = []
    var entities: [Value] = [], hasTranslation = false, hasSummary = false
    for attribute in message.attributes {
        if let edited = attribute as? EditedMessageAttribute, !edited.isHidden { editedAt = Int(edited.date) } else if let reply = attribute as? ReplyMessageAttribute {
            replyToMessageId = project(reply.messageId)
            if let repliedAuthor = message.associatedMessages[reply.messageId]?.author { replyToAuthorId = project(repliedAuthor.id) }
        } else if let thread = attribute as? ReplyThreadMessageAttribute { replyCount = Int(thread.count) } else if let viewCount = attribute as? ViewCountMessageAttribute {
            views = viewCount.count
        } else if let forwardCount = attribute as? ForwardCountMessageAttribute { forwards = forwardCount.count } else if let reactionAttr = attribute as? ReactionsMessageAttribute {
            reactions = reactionAttr.reactions.prefix(40).map { item in
                TelegramReadRecords.reactionCount(reaction: project(item.value), count: Int(item.count), isSelected: item.isSelected)
            }
        } else if let textEntities = attribute as? TextEntitiesMessageAttribute {
            entities = textEntities.entities.prefix(32).compactMap { projectTextEntity($0) }
        } else if attribute is TranslationMessageAttribute {
            hasTranslation = true
        } else if let summary = attribute as? SummarizationMessageAttribute, summary.summary != nil || !summary.translated.isEmpty { hasSummary = true }
    }
    let media = message.media
    var webPageValue: Value = .null
    for item in media {
        if let webpage = item as? TelegramMediaWebpage, case let .Loaded(content) = webpage.content {
            webPageValue = TelegramReadRecords.webPage(
                url: content.url, siteName: content.websiteName, title: content.title, description: content.text, hasImage: content.image != nil)
            break
        }
    }
    let projectedMedia: Value
    if media.isEmpty { projectedMedia = .list([]) } else {
        let mediaMessageId = message.containsSecretMedia || message.isCopyProtected() ? nil : message.id
        projectedMedia = projectList(media) { project($0, messageId: mediaMessageId) }
    }
    let chatId = message.id.peerId
    let author: Peer? = message.author ?? (message.peers[chatId] as? TelegramChannel).flatMap { channel in channelKind(channel) == "channel" ? channel : nil }
    let peerId = page.chatValue(chatId), authorRecord = author.map { page.authorValue($0, chatId: chatId, peerId: peerId) } ?? .null
    return TelegramReadRecords.message(id: id, peerId: peerId, author: authorRecord, text: message.text, timestamp: Int(message.timestamp),
        isIncoming: message.flags.contains(.Incoming), media: projectedMedia, isRead: isRead, isEdited: editedAt != nil,
        editedAt: editedAt, isPinned: message.tags.contains(.pinned), replyToMessageId: replyToMessageId,
        threadId: message.threadId.map(project) ?? .null, replyCount: replyCount,
        groupingKey: message.groupingKey.map(project) ?? .null, views: views, forwards: forwards, reactions: .list(reactions),
        hasTranslation: hasTranslation, hasSummary: hasSummary, entities: .list(entities), webPage: webPageValue, replyToAuthorId: replyToAuthorId)
}
private func projectTextEntity(_ entity: MessageTextEntity) -> Value? {
    let offset = entity.range.lowerBound, length = max(0, entity.range.upperBound - entity.range.lowerBound)
    switch entity.type {
    case .Url: return TelegramReadRecords.messageEntity(kind: "url", offset: offset, length: length)
    case let .TextUrl(url): return TelegramReadRecords.messageEntity(kind: "textUrl", offset: offset, length: length, url: url)
    case .Mention: return TelegramReadRecords.messageEntity(kind: "mention", offset: offset, length: length)
    case let .TextMention(peerId): return TelegramReadRecords.messageEntity(kind: "textMention", offset: offset, length: length, peerId: project(peerId))
    case .Hashtag: return TelegramReadRecords.messageEntity(kind: "hashtag", offset: offset, length: length)
    case .BotCommand: return TelegramReadRecords.messageEntity(kind: "botCommand", offset: offset, length: length)
    case .Email: return TelegramReadRecords.messageEntity(kind: "email", offset: offset, length: length)
    case .PhoneNumber: return TelegramReadRecords.messageEntity(kind: "phone", offset: offset, length: length)
    case .Code: return TelegramReadRecords.messageEntity(kind: "code", offset: offset, length: length)
    case let .Pre(language): return TelegramReadRecords.messageEntity(kind: "pre", offset: offset, length: length, language: language)
    case .Bold: return TelegramReadRecords.messageEntity(kind: "bold", offset: offset, length: length)
    case .Italic: return TelegramReadRecords.messageEntity(kind: "italic", offset: offset, length: length)
    case .Spoiler: return TelegramReadRecords.messageEntity(kind: "spoiler", offset: offset, length: length)
    case .CustomEmoji: return TelegramReadRecords.messageEntity(kind: "customEmoji", offset: offset, length: length)
    default: return nil
    }
}
func project(_ item: EngineChatList.Item) -> Value {
    guard let renderedPeer = item.renderedPeer.peer else { return .null }
    let peer = project(renderedPeer)
    guard peer != .null else { return .null }
    let chatId = project(renderedPeer.id)
    let id: Value = switch item.id {
    case let .chatList(peerId): project(peerId)
    case let .forum(threadId): .string("thread:" + String(threadId))
    }
    guard id != .null else { return .null }
    let isForum: Bool = if case let .channel(channel) = renderedPeer { channel.flags.contains(.isForum) } else { false }
    let isPinned: Bool = if case let .chatList(index) = item.index { index.pinningIndex != nil } else { false }
    return TelegramReadRecords.chat(id: id, peerId: chatId, peer: peer, title: item.forumTopicData?.title,
        lastMessageTimestamp: item.messages.first.map { Int($0.timestamp) }, unreadCount: Int(item.readCounters?.count ?? 0),
        isUnread: item.readCounters?.isUnread ?? false, isMuted: item.isMuted, isPinned: isPinned, isForum: isForum)
}
func projectChatListEntry(_ data: ChatListEntry.MessageEntryData) -> Value? {
    guard let rawPeer = data.renderedPeer.peer else { return nil }
    let id = project(rawPeer.id), peer = projectPeer(EnginePeer(rawPeer), id: id)
    guard peer != .null else { return nil }
    let readCounters = data.readState.map { EnginePeerReadCounters(state: $0) }
    let isForum = (rawPeer as? TelegramChannel)?.flags.contains(.isForum) ?? false
    return TelegramReadRecords.chat(id: id, peerId: id, peer: peer,
        title: data.forumTopicData?.info.data.get(MessageHistoryThreadData.self)?.info.title ?? LoomTelegramReadHooks.peerDisplayTitle(rawPeer),
        lastMessageTimestamp: data.messages.first.map { Int($0.timestamp) }, unreadCount: Int(readCounters?.count ?? 0),
        isUnread: readCounters?.isUnread ?? false, isMuted: data.isRemovedFromTotalUnreadCount, isPinned: data.index.pinningIndex != nil, isForum: isForum,
        unreadMentionCount: Int(data.messageCounters[.mention]?.count ?? 0), unreadReactionCount: Int(data.messageCounters[.reaction]?.count ?? 0),
        unreadPollVoteCount: Int(data.messageCounters[.pollVote]?.count ?? 0), cursor: makeChatCursor(data)?.string)
}
func project(_ folder: ChatListFilter) -> Value {
    switch folder {
    case .allChats: return [ "id": 0, "title": .null, "emoticon": .null, "categories": .list([]), "excludeMuted": false, "excludeRead": false,
            "excludeArchived": false, "isShared": false, "pinnedPeerIds": .list([]), "includePeerIds": .list([]), "excludePeerIds": .list([])]
    case let .filter(id, title, emoticon, data):
        var categories: [Value] = []
        if data.categories.contains(.contacts) { categories.append("contacts") }
        if data.categories.contains(.nonContacts) { categories.append("nonContacts") }
        if data.categories.contains(.groups) { categories.append("groups") }
        if data.categories.contains(.channels) { categories.append("channels") }
        if data.categories.contains(.bots) { categories.append("bots") }
        return [ "id": project(id), "title": project(title.text), "emoticon": projectOptional(emoticon, project),
            "categories": .list(categories), "excludeMuted": .bool(data.excludeMuted), "excludeRead": .bool(data.excludeRead),
            "excludeArchived": .bool(data.excludeArchived), "isShared": .bool(data.isShared), "pinnedPeerIds": projectList(data.includePeers.pinnedPeers, project),
            "includePeerIds": projectList(data.includePeers.peers, project), "excludePeerIds": projectList(data.excludePeers, project)]
    }
}
func projectCommunitiesState(_ state: CommunitiesState) -> Value { ["communityIds": projectOptional(state.communityIds) { projectList($0, project) }] }
func projectPeerThreads(_ value: ([(id: Int64, peer: EnginePeer?, data: MessageHistoryThreadData?)], Bool)) -> Value {
    let items: [Value] = value.0.prefix(200).map { entry in
        ["threadId": project(entry.id), "peer": projectOptional(entry.peer, project), "data": projectOptional(entry.data, projectThreadData)]
    }
    return ["items": .list(items), "isLoading": .bool(value.1)]
}
func projectThreadData(_ data: MessageHistoryThreadData) -> Value {
    ["title": project(data.info.title), "iconColor": project(data.info.iconColor),
        "iconFileId": projectOptional(data.info.icon, project), "creationDate": project(data.creationDate),
        "authorId": project(data.author), "unreadCount": project(data.incomingUnreadCount),
        "isMarkedUnread": .bool(data.isMarkedUnread), "isClosed": .bool(data.isClosed), "isHidden": .bool(data.isHidden),
        "maxIncomingReadId": project(data.maxIncomingReadId), "maxOutgoingReadId": project(data.maxOutgoingReadId), "maxKnownMessageId": project(data.maxKnownMessageId)]
}
private let presenceShape = LoomShape.builder(["isHidden", "isOnline", "lastSeenAt", "status"])
private let offlinePresence = TelegramReadRecords.presence(status: "offline", isOnline: false)

enum PresenceClock {
    private final class Source: @unchecked Sendable {
        private let lock = NSLock()
        private var difference: () -> TimeInterval? = { nil }
        private var last: TimeInterval = 0
        func follow(_ source: @escaping () -> TimeInterval?) { lock.lock(); difference = source; lock.unlock() }
        var timeDifference: TimeInterval {
            lock.lock(); defer { lock.unlock() }
            if let value = difference() { last = value }
            return last
        }
    }
    private static let source = Source()
    static func follow(_ source: @escaping () -> TimeInterval?) { self.source.follow(source) }
    static var timeDifference: TimeInterval { source.timeDifference }
}

private struct PresenceVariants {
    let visible: Value, hidden: Value
    init(_ status: String) {
        visible = TelegramReadRecords.presence(status: status, isOnline: false)
        hidden = TelegramReadRecords.presence(status: status, isOnline: false, isHidden: true)
    }
    static let recently = PresenceVariants("recently"), lastWeek = PresenceVariants("lastWeek"), lastMonth = PresenceVariants("lastMonth")
}
func projectPresence(_ presence: EnginePeer.Presence) -> Value {
    projectPresence(presence, timeDifference: PresenceClock.timeDifference, relativeTo: Int32(clamping: Int64(Date().timeIntervalSince1970)))
}
private func serverSecond(_ local: Int32, _ timeDifference: TimeInterval) -> Int {
    Int(local) + Int(timeDifference)
}
func projectPresence(_ presence: EnginePeer.Presence, timeDifference: TimeInterval, relativeTo now: Int32) -> Value {
    let reading = readUserPresence(presence, timeDifference: timeDifference, relativeTo: now)
    switch reading.kind {
    case .longAgo: return offlinePresence
    case .online: return presenceShape.make([.bool(false), .bool(true), .int(serverSecond(reading.at, timeDifference)), .string("online")])
    case .lastSeen: return presenceShape.make([.bool(false), .bool(false), .int(serverSecond(reading.at, timeDifference)), .string("lastSeen")])
    case .recently: return reading.isHidden ? PresenceVariants.recently.hidden : PresenceVariants.recently.visible
    case .lastWeek: return reading.isHidden ? PresenceVariants.lastWeek.hidden : PresenceVariants.lastWeek.visible
    case .lastMonth: return reading.isHidden ? PresenceVariants.lastMonth.hidden : PresenceVariants.lastMonth.visible
    }
}
func projectRawPresence(_ raw: PeerPresence) -> Value {
    projectRawPresence(raw, timeDifference: PresenceClock.timeDifference, relativeTo: Int32(clamping: Int64(Date().timeIntervalSince1970)))
}
func projectRawPresence(_ raw: PeerPresence, timeDifference: TimeInterval, relativeTo now: Int32) -> Value {
    guard let presence = raw as? TelegramUserPresence else { return TelegramReadRecords.presence(status: "unknown", isOnline: false) }
    return projectPresence(EnginePeer.Presence(presence), timeDifference: timeDifference, relativeTo: now)
}
private let contactShape = LoomShape.builder(["peer", "presence"])
private func projectContacts<Peers: Collection>(_ peers: Peers, presences: [PeerId: EnginePeer.Presence]?) -> Value where Peers.Element == EnginePeer {
    var items: [Value] = []
    items.reserveCapacity(peers.count)
    for peer in peers {
        let peerValue = project(peer)
        guard peerValue != .null else { continue }
        let presence = presences?[peer.id].map(projectPresence) ?? .null
        items.append(contactShape.make([peerValue, presence]))
    }
    return .list(items)
}
func projectContactsWithPresence(_ list: EngineContactList) -> Value { projectContacts(list.peers.prefix(200), presences: list.presences) }
func contactOrder(_ peers: [EnginePeer], through end: Int) -> [(id: Int64, index: Int)] {
    func id(_ index: Int) -> Int64 {
        if case let .user(user) = peers[index] { return user.id.toInt64() }
        return peers[index].id.toInt64()
    }

    guard end > 0 else { return [] }
    if end > peers.count / 4 {
        var order = peers.indices.map { (id: id($0), index: $0) }
        order.sort { $0.id < $1.id }
        return order
    }
    let last = peers.count - 1, backwards = id(0) > id(last)
    var best = peers.indices.prefix(end).map { offset in
        let index = backwards ? last - offset : offset
        return (id: id(index), index: index)
    }
    func siftDown(from start: Int, to limit: Int) {
        let candidate = best[start]
        var parent = start
        while parent * 2 + 1 < limit {
            var child = parent * 2 + 1
            if child + 1 < limit, best[child] < best[child + 1] { child += 1 }
            if best[child] <= candidate { break }
            best[parent] = best[child]
            parent = child
        }
        best[parent] = candidate
    }
    for index in (0..<(end / 2)).reversed() { siftDown(from: index, to: end) }
    for offset in end..<peers.count {
        let index = backwards ? last - offset : offset, candidate = (id: id(index), index: index)
        if candidate < best[0] {
            best[0] = candidate
            siftDown(from: 0, to: end)
        }
    }
    for index in (1..<end).reversed() {
        best.swapAt(0, index)
        siftDown(from: 0, to: index)
    }
    return best
}
func projectContactPage(_ list: EngineContactList, offset: Int, count: Int, withPresence: Bool) -> Value {
    let peers = list.peers, start = min(offset, peers.count), end = start + min(count, peers.count - start)
    let items: Value
    if start == end { items = .list([]) } else {
        let order = contactOrder(peers, through: end), slice = order[start..<end].lazy.map { peers[$0.index] }
        items = projectContacts(slice, presences: withPresence ? list.presences : nil)
    }
    let hasMore = end < peers.count, nextCursor = hasMore ? TelegramReadOffsetCursor.token(end) : nil
    return TelegramReadRecords.page(items: items, hasEarlier: hasMore, hasLater: start > 0, nextCursor: nextCursor)
}
func projectPeerInfo(_ view: PeerView) -> Value {
    guard let rawPeer = view.peers[view.peerId] else { return .null }
    let enginePeer = EnginePeer(rawPeer), peerValue = project(enginePeer)
    guard peerValue != .null else { return .null }
    var bio: String?, memberCount: Int?, adminCount: Int?
    var isVerified = false, isPremium = false, isScam = false, isFake = false, isSupport = false, isBot = false, isForum = false, isCreator = false
    var isAdmin = false, canViewStats = false, canViewMembers = false, autoTranslateEnabled = false, translationHidden = false
    var commonGroupCount: Int?, pinnedMessageId: Value = .null, linkedDiscussionPeerId: Value = .null, personalChannelId: Value = .null, starGiftsCount: Int?
    var birthday: Value = .null
    if let user = rawPeer as? TelegramUser {
        (isVerified, isPremium, isScam) = (user.flags.contains(.isVerified), user.flags.contains(.isPremium), user.flags.contains(.isScam))
        (isFake, isSupport, isBot) = (user.flags.contains(.isFake), user.flags.contains(.isSupport), user.botInfo != nil)
        if let cached = view.cachedData as? CachedUserData {
            (bio, translationHidden, commonGroupCount) = (cached.about, cached.flags.contains(.translationHidden), Int(cached.commonGroupCount))
            (pinnedMessageId, starGiftsCount) = (cached.pinnedMessageId.map(project) ?? .null, cached.starGiftsCount.map(Int.init))
            if case let .known(channel) = cached.personalChannel, let channel { personalChannelId = project(channel.peerId) }
            if let b = cached.birthday { birthday = .record(["day": project(b.day), "month": project(b.month), "year": projectOptional(b.year, project)]) }
        }
    } else if let group = rawPeer as? TelegramGroup {
        memberCount = Int(group.participantCount)
        switch group.role {
        case .creator: (isCreator, isAdmin) = (true, true)
        case .admin: isAdmin = true
        case .member: break
        }
        canViewMembers = true
        if let cached = view.cachedData as? CachedGroupData {
            (bio, translationHidden) = (cached.about, cached.flags.contains(.translationHidden))
            pinnedMessageId = cached.pinnedMessageId.map(project) ?? .null
        }
    } else if let channel = rawPeer as? TelegramChannel {
        (isVerified, isScam, isFake) = (channel.flags.contains(.isVerified), channel.flags.contains(.isScam), channel.flags.contains(.isFake))
        (isForum, isCreator) = (channel.flags.contains(.isForum), channel.flags.contains(.isCreator))
        (isAdmin, autoTranslateEnabled) = (isCreator || channel.adminRights != nil, channel.flags.contains(.autoTranslateEnabled))
        if let cached = view.cachedData as? CachedChannelData {
            (bio, memberCount) = (cached.about, cached.participantsSummary.memberCount.map(Int.init))
            (adminCount, canViewStats) = (cached.participantsSummary.adminCount.map(Int.init), cached.flags.contains(.canViewStats))
            canViewMembers = cached.flags.contains(.canDisplayParticipants) || isAdmin
            (translationHidden, pinnedMessageId) = (cached.flags.contains(.translationHidden), cached.pinnedMessageId.map(project) ?? .null)
            starGiftsCount = cached.starGiftsCount.map(Int.init)
            if case let .known(linkedId) = cached.linkedDiscussionPeerId, let linkedId { linkedDiscussionPeerId = project(linkedId) }
        }
    }
    let isMuted = PeerMuteRules.isMuted(view.notificationSettings, byDefault: false, serverNow: PeerMuteRules.serverNow())
    let presence = view.peerPresences[view.peerId].map(projectRawPresence) ?? .null, storyStats = view.storyStats.map(projectStoryStats) ?? .null
    return [ "peer": peerValue, "bio": bio.map(project) ?? .null, "memberCount": memberCount.map(Value.int) ?? .null,
        "adminCount": adminCount.map(Value.int) ?? .null, "isVerified": .bool(isVerified), "isPremium": .bool(isPremium),
        "isScam": .bool(isScam), "isFake": .bool(isFake), "isSupport": .bool(isSupport), "isBot": .bool(isBot),
        "isForum": .bool(isForum), "isCreator": .bool(isCreator), "isAdmin": .bool(isAdmin), "isContact": .bool(view.peerIsContact),
        "canViewStats": .bool(canViewStats), "canViewMembers": .bool(canViewMembers), "isMuted": .bool(isMuted),
        "autoTranslateEnabled": .bool(autoTranslateEnabled), "translationHidden": .bool(translationHidden),
        "commonGroupCount": commonGroupCount.map(Value.int) ?? .null, "pinnedMessageId": pinnedMessageId,
        "linkedDiscussionPeerId": linkedDiscussionPeerId, "personalChannelId": personalChannelId,
        "starGiftsCount": starGiftsCount.map(Value.int) ?? .null, "birthday": birthday, "presence": presence, "storyStats": storyStats]
}
func projectChannelMember(_ item: RenderedChannelParticipant) -> Value? {
    let peer = project(item.peer)
    guard peer != .null else { return nil }
    let role: String, joinedAt: Int?
    switch item.participant {
    case .creator: (role, joinedAt) = ("creator", nil)
    case let .member(_, invitedAt, adminInfo, banInfo, _, _):
        joinedAt = Int(invitedAt)
        if adminInfo != nil { role = "admin" } else if let banInfo {
            role = banInfo.rights.flags.contains(.banReadMessages) ? "banned" : "restricted"
        } else { role = "member" }
    }
    let presence = item.presences[item.peer.id].map(projectRawPresence) ?? .null
    return TelegramReadRecords.member(peer: peer, role: role, rank: item.participant.rank, joinedAt: joinedAt, presence: presence)
}
func projectStoryStats(_ stats: PeerStoryStats) -> Value {
    ["totalCount": project(stats.totalCount), "unseenCount": project(stats.unseenCount),
        "hasUnseenCloseFriends": .bool(stats.hasUnseenCloseFriends), "hasLiveItems": .bool(stats.hasLiveItems)]
}
func projectCallItem(message: EngineMessage, group: [EngineMessage]) -> Value? {
    let id = project(message.id)
    guard id != .null else { return nil }
    var isVideo = false
    var duration: Int?, discardReason: String?
    for media in message.media {
        if let action = media as? TelegramMediaAction, case let .phoneCall(_, reason, callDuration, video) = action.action {
            (isVideo, duration) = (video, callDuration.map(Int.init))
            if let reason {
                switch reason {
                case .missed: discardReason = "missed"
                case .disconnect: discardReason = "disconnect"
                case .hangup: discardReason = "hangup"
                case .busy: discardReason = "busy"
                }
            }
            break
        }
    }
    let peer = message.peers[message.id.peerId].map { project(EnginePeer($0)) } ?? .null, allIds = ([message] + group).map(\.id)
    return TelegramReadRecords.callItem(id: id, peerId: project(message.id.peerId), peer: peer, timestamp: Int(message.timestamp),
        isIncoming: message.flags.contains(.Incoming), isVideo: isVideo, duration: duration, discardReason: discardReason,
        count: 1 + group.count, messageIds: projectList(allIds, project))
}
func projectSavedMessageTags(_ tags: [SavedMessageTags.Tag], files: [Int64: TelegramMediaFile]) -> Value {
    .list(tags.prefix(200).map { tag in
        let file: Value = if case let .custom(fileId) = tag.reaction, let media = files[fileId] { project(media) } else { .null }
        return TelegramReadRecords.savedTag(reaction: project(tag.reaction), title: tag.title, count: tag.count, file: file)
    })
}
func projectSavedTagStats(_ stats: [MessageReaction.Reaction: Int]) -> Value {
    let sorted = stats.sorted { $0.value > $1.value }.prefix(200)
    return .list(sorted.map { reaction, count in .record(["reaction": project(reaction), "count": .int(count)]) })
}
func projectEmojiCategories(_ categories: EmojiSearchCategories) -> Value {
    .record(["groups": .list(categories.groups.prefix(200).map { group in
            let kind: String = switch group.kind {
            case .generic: "generic"
            case .greeting: "greeting"
            case .premium: "premium"
            }
            return [ "id": project(group.id), "title": project(group.title), "kind": .string(kind), "identifiers": projectList(group.identifiers, project)]
        })])
}
func projectGifSearchResults(_ collection: ChatContextResultCollection) -> Value {
    let items = collection.results.prefix(200).compactMap { result -> Value? in
        switch result {
        case let .internalReference(item):
            let media = item.file.map(project) ?? item.image.map(project) ?? .null
            guard media != .null else { return nil }
            return [ "id": project(item.id), "type": project(item.type), "title": projectOptional(item.title, project), "media": media]
        case let .externalReference(item): return [ "id": project(item.id), "type": project(item.type), "title": projectOptional(item.title, project), "media": .null]
        }
    }
    return ["items": .list(items), "nextCursor": collection.nextOffset.flatMap { $0.isEmpty ? nil : .string($0) } ?? .null]
}
func projectProfileGift(_ item: ProfileGiftsContext.State.StarGift) -> Value {
    TelegramReadRecords.profileGift(gift: project(item.gift), fromPeer: projectOptional(item.fromPeer, project), date: Int(item.date), text: item.text,
        isSavedToProfile: item.savedToProfile, isPinned: item.pinnedToTop, number: item.number.map(Int.init),
        canUpgrade: item.canUpgrade, convertStars: item.convertStars.map(Int.init))
}
func projectTranslationAvailability(config: AppConfiguration, peerView: PeerView?) -> Value {
    var manualEnabled = true, autoEnabled = true, summaryEnabled = false
    if let data = config.data {
        if let value = data["translations_manual_enabled"] as? String { manualEnabled = value == "enabled" }
        if let value = data["translations_auto_enabled"] as? String { autoEnabled = value == "enabled" }
        if let value = data["ai_compose_styles"] as? [Any], !value.isEmpty { summaryEnabled = true }
        if let value = data["summarize_enabled"] as? Bool { summaryEnabled = value }
    }
    var peerAutoTranslate: Value = .null, peerTranslationHidden: Value = .null
    if let peerView {
        if let channel = peerView.peers[peerView.peerId] as? TelegramChannel { peerAutoTranslate = .bool(channel.flags.contains(.autoTranslateEnabled)) }
        if let cached = peerView.cachedData as? CachedUserData { peerTranslationHidden = .bool(cached.flags.contains(.translationHidden)) } else if let cached = peerView.cachedData as? CachedChannelData {
            peerTranslationHidden = .bool(cached.flags.contains(.translationHidden))
        } else if let cached = peerView.cachedData as? CachedGroupData { peerTranslationHidden = .bool(cached.flags.contains(.translationHidden)) }
    }
    return TelegramReadRecords.translationAvailability(
        manualEnabled: manualEnabled, autoEnabled: autoEnabled, summaryEnabled: summaryEnabled, peerAutoTranslate: peerAutoTranslate,
        peerTranslationHidden: peerTranslationHidden)
}
func projectMessageSummary(_ message: EngineMessage) -> Value {
    var summaryText: String?, summaryFromLang: String?, translationText: String?, translationToLang: String?
    for attr in message.attributes {
        if let summary = attr as? SummarizationMessageAttribute {
            (summaryFromLang, summaryText) = (summary.fromLang, summary.summary?.text ?? summary.translated.values.first?.text)
        } else if let translation = attr as? TranslationMessageAttribute {
            (translationText, translationToLang) = (translation.text, translation.toLang)
        }
    }
    return TelegramReadRecords.messageSummary(messageId: project(message.id), hasSummary: summaryText != nil, summaryText: summaryText, summaryFromLang: summaryFromLang,
        hasTranslation: translationText != nil, translationText: translationText, translationToLang: translationToLang)
}
private func projectStatsValue(_ value: StatsValue) -> Value { .record(["current": project(value.current), "previous": project(value.previous)]) }
func projectChannelStats(_ stats: ChannelStats) -> Value {
    let interactions: [Value] = stats.postInteractions.prefix(100).map { post in
        let idValue: Value, kind: String
        switch post.postId {
        case let .message(id): (kind, idValue) = ("message", project(id))
        case let .story(peerId, id):
            (kind, idValue) = ("story", .string("story:\(peerId.namespace._internalGetInt32Value()):\(peerId.id._internalGetInt64Value()):\(id)"))
        }
        return [ "kind": .string(kind), "id": idValue, "views": project(post.views), "forwards": project(post.forwards), "reactions": project(post.reactions)]
    }
    return [ "periodStart": project(stats.period.minDate), "periodEnd": project(stats.period.maxDate),
        "followers": projectStatsValue(stats.followers), "viewsPerPost": projectStatsValue(stats.viewsPerPost),
        "sharesPerPost": projectStatsValue(stats.sharesPerPost), "reactionsPerPost": projectStatsValue(stats.reactionsPerPost),
        "viewsPerStory": projectStatsValue(stats.viewsPerStory), "sharesPerStory": projectStatsValue(stats.sharesPerStory),
        "reactionsPerStory": projectStatsValue(stats.reactionsPerStory), "enabledNotificationsValue": project(stats.enabledNotifications.value),
        "enabledNotificationsTotal": project(stats.enabledNotifications.total), "postInteractions": .list(interactions)]
}
func projectGroupStats(_ stats: GroupStats) -> Value {
    .record(["periodStart": project(stats.period.minDate), "periodEnd": project(stats.period.maxDate),
        "members": projectStatsValue(stats.members), "messages": projectStatsValue(stats.messages),
        "viewers": projectStatsValue(stats.viewers), "posters": projectStatsValue(stats.posters), "topPosters": .list(stats.topPosters.prefix(50).map {
            .record(["peerId": project($0.peerId), "messageCount": project($0.messageCount), "averageChars": project($0.averageChars)])
        }), "topAdmins": .list(stats.topAdmins.prefix(50).map {
            .record(["peerId": project($0.peerId), "deletedCount": project($0.deletedCount), "kickedCount": project($0.kickedCount), "bannedCount": project($0.bannedCount)])
        }), "topInviters": .list(stats.topInviters.prefix(50).map { .record(["peerId": project($0.peerId), "inviteCount": project($0.inviteCount)]) })])
}
func projectMessageStats(_ stats: MessageStats) -> Value {
    ["views": project(stats.views), "forwards": project(stats.forwards), "reactions": project(stats.reactions),
        "interactionsGraphDelta": project(stats.interactionsGraphDelta)]
}
func project(_ result: SearchMessagesResult) -> Value {
    .record(["messages": projectSearchMessages(result.messages), "totalCount": project(result.totalCount), "isComplete": .bool(result.completed)])
}
private let loadedMessagesShape = LoomShape.builder(["messages", "status"])
func project(_ result: GetMessagesResult) -> Value {
    switch result {
    case .progress: return loadedMessagesShape.make([.list([]), "loading"])
    case let .result(messages): return loadedMessagesShape.make([projectMessages(messages.prefix(200)), "ready"])
    }
}
private let representationShape = LoomShape.builder(["height", "resourceId", "width"])
func project(_ representation: TelegramMediaImageRepresentation) -> Value {
    representationShape.make([project(representation.dimensions.height), .string(representation.resource.id.stringRepresentation), project(representation.dimensions.width)])
}
private func projectRepresentations(_ images: [TelegramMediaImageRepresentation]) -> Value { .list(images.prefix(200).map(project)) }
func project(_ file: TelegramMediaFile) -> Value { project(file, image: file.isCustomEmoji ? "emoji:\(file.fileId.id)" : nil) }
private func project(_ file: TelegramMediaFile, image: String?) -> Value {
    let id = project(file.fileId)
    guard id != .null else { return .null }
    return TelegramReadRecords.media(kind: "file", id: id, resourceId: file.resource.id.stringRepresentation, image: image, mimeType: file.mimeType,
                                     representations: projectRepresentations(file.previewRepresentations), fileKind: projectFileKind(file), fileName: file.fileName,
                                     duration: file.duration.flatMap { $0.isFinite && $0 >= 0 ? Int($0.rounded()) : nil })
}
private func projectFileKind(_ file: TelegramMediaFile) -> String {
    if file.isSticker || file.isAnimatedSticker || file.isVideoSticker { return "sticker" }
    if file.isInstantVideo { return "round" }
    if file.isVoice { return "voice" }
    if file.isAnimated { return "gif" }
    if file.isVideo { return "video" }
    if file.isMusic { return "audio" }
    return "document"
}
func project(_ file: TelegramMediaFile.Accessor) -> Value { project(file._parse()) }
func project(_ image: TelegramMediaImage) -> Value { project(image, image: nil) }
private func project(_ value: TelegramMediaImage, image: String?) -> Value {
    let id = project(value.imageId)
    guard id != .null else { return .null }
    return TelegramReadRecords.media(kind: "photo", id: id, resourceId: value.representations.last?.resource.id.stringRepresentation,
                                     image: image, representations: projectRepresentations(value.representations))
}
func project(_ value: EngineMedia) -> Value { project(value._asMedia()) }
func project(_ value: any Media) -> Value { project(value, messageId: nil) }
private func project(_ value: any Media, messageId: MessageId?) -> Value {
    let imageKey = messageId.map { "\($0.peerId.toInt64())_\($0.namespace)_\($0.id)" }
    if let item = value as? TelegramMediaImage { return project(item, image: messageId.flatMap { project($0).asString }.map { "photo:" + $0 }) }
    if let item = value as? TelegramMediaFile { return project(item, image: imageKey.map { "file:" + $0 } ?? (item.isCustomEmoji ? "emoji:\(item.fileId.id)" : nil)) }
    return .null
}
private func messageImageChat(_ record: LoomRecord) -> PeerId? {
    guard case let .string(name)? = record["image"] else { return nil }
    if name.hasPrefix("photo:") { return TelegramReadMessageID(String(name.dropFirst(6))).map { peerID($0.peer) } }
    return name.hasPrefix("file:") ? Int64(name.dropFirst(5).prefix { $0 != "_" }).map { PeerId($0) } : nil
}
func messageImageChats(_ value: Value) -> Set<PeerId> {
    switch value {
    case let .list(items): return items.reduce(into: []) { $0.formUnion(messageImageChats($1)) }
    case let .record(record): return record.values.reduce(into: messageImageChat(record).map { [$0] } ?? []) { $0.formUnion(messageImageChats($1)) }
    default: return []
    }
}
func hidingMessageImages(_ value: Value, of chats: Set<PeerId>) -> Value {
    switch value {
    case let .list(items): return .list(items.map { hidingMessageImages($0, of: chats) })
    case var .record(record):
        if let chat = messageImageChat(record), chats.contains(chat) { record["image"] = .null }
        return .record(LoomRecord(shape: record.shape, values: record.values.map { hidingMessageImages($0, of: chats) }))
    default: return value
    }
}
func project(_ value: StickerPackCollectionInfo) -> Value { project(StickerPackCollectionInfo.Accessor(value)) }
func project(_ value: StickerPackCollectionInfo.Accessor) -> Value {
    TelegramReadRecords.pack(id: "pack:\(value.id.namespace):\(value.id.id)", title: value.title, name: value.shortName, count: Int(value.count))
}
func project(_ value: StickerPackItem) -> Value { .record(["id": project(value.index.id), "file": project(value.file)]) }
func project(_ value: any ItemCollectionItem) -> Value { projectOptional(value as? StickerPackItem, project) }
func project(_ value: FoundStickerItem) -> Value { .record(["file": project(value.file), "emoji": projectList(value.stringRepresentations, project)]) }
func project(_ value: FoundStickerSets) -> Value {
    .record(["packs": projectList(value.infos) { info in
        guard let pack = info.1 as? StickerPackCollectionInfo else { return .null }
        return ["pack": project(pack), "installed": .bool(info.3), "preview": projectOptional(info.2, project)]
    }, "items": projectList(value.entries) { project($0.item) }])
}
func project(_ value: LoadedStickerPack) -> Value {
    switch value {
    case .none: return .record(["status": "missing"])
    case .fetching: return .record(["status": "loading"])
    case let .result(info, items, installed): return stickerPack(info, items: projectList(items, project), installed: installed)
    }
}
func project(_ value: CachedStickerPackResult) -> Value {
    switch value {
    case .none: return .record(["status": "missing"])
    case .fetching: return .record(["status": "loading"])
    case let .result(info, items, installed): return stickerPack(info, items: projectList(items, project), installed: installed)
    }
}
private func stickerPack(_ info: StickerPackCollectionInfo.Accessor, items: Value, installed: Bool) -> Value {
    .record(["status": "ready", "pack": project(info), "items": items, "installed": .bool(installed)])
}
func project(_ value: PeerSpecificStickerPackData) -> Value {
    .record(["pack": projectOptional(value.packInfo) { project($0.0) },
             "items": projectOptional(value.packInfo) { projectList($0.1, project) }, "canSetup": .bool(value.canSetup)])
}
func project(_ value: AvailableReactions.Reaction) -> Value {
    .record(["reaction": project(value.value), "title": project(value.title),
             "isEnabled": .bool(value.isEnabled), "isPremium": .bool(value.isPremium), "icon": project(value.staticIcon)])
}
public func project(_ value: MessageReaction.Reaction) -> Value {
    switch value {
    case let .builtin(text): return TelegramReadRecords.reaction(kind: "emoji", value: .string(text))
    case let .custom(id): return TelegramReadRecords.reaction(kind: "custom", value: project(id))
    case .stars: return TelegramReadRecords.reaction(kind: "stars")
    }
}
func project(_ value: StarGift) -> Value {
    switch value {
    case let .generic(gift): return TelegramReadRecords.gift(kind: "catalog", id: String(gift.id), title: projectOptional(gift.title, project),
            media: project(gift.file, image: "sticker:gift:\(gift.id)"), stars: Int(gift.price), convertStars: Int(gift.convertStars),
            availabilityRemains: gift.availability.map { Int($0.remains) }, availabilityTotal: gift.availability.map { Int($0.total) }, soldOut: gift.soldOut != nil)
    case let .unique(gift): return project(gift)
    }
}
func projectStarsTransaction(_ tx: StarsContext.State.Transaction) -> Value {
    let peerValue: Value, peerKind: String
    switch tx.peer {
    case let .peer(peer): (peerValue, peerKind) = (project(peer), "peer")
    case .appStore: (peerValue, peerKind) = (.null, "appStore")
    case .playMarket: (peerValue, peerKind) = (.null, "playMarket")
    case .fragment: (peerValue, peerKind) = (.null, "fragment")
    case .premiumBot: (peerValue, peerKind) = (.null, "premiumBot")
    case .ads: (peerValue, peerKind) = (.null, "ads")
    case .apiLimitExtension: (peerValue, peerKind) = (.null, "apiLimitExtension")
    case .unsupported: (peerValue, peerKind) = (.null, "unsupported")
    }
    return TelegramReadRecords.starsTransaction(id: tx.id, amount: Int(tx.count.amount.value), nanos: Int(tx.count.amount.nanos), timestamp: Int(tx.date), peer: peerValue,
        peerKind: peerKind, title: tx.title, isPending: tx.flags.contains(.isPending), isGift: tx.flags.contains(.isGift) || tx.starGift != nil)
}
func project(_ value: StarGift.UniqueGift) -> Value {
    let file = value.attributes.lazy.compactMap { attribute -> TelegramMediaFile? in
        if case let .model(_, file, _, _) = attribute { return file }
        return nil
    }.first
    return TelegramReadRecords.gift(kind: "collectible", id: String(value.id), title: project(value.title),
                                    media: projectOptional(file, project), slug: value.slug, number: Int(value.number))
}
func project(_ value: TelegramWallpaper) -> Value {
    switch value {
    case .builtin: return .record(["kind": "builtin"])
    case let .color(color): return .record(["kind": "color", "color": project(color)])
    case let .gradient(gradient): return .record(["kind": "gradient", "colors": projectList(gradient.colors, project)])
    case let .image(representations, _): return .record(["kind": "photo", "representations": projectRepresentations(representations)])
    case let .file(file): return .record(["kind": "file", "id": project(file.id), "file": project(file.file)])
    case let .emoticon(text): return .record(["kind": "emoji", "emoji": project(text)])
    }
}
func projectPeerMap<Item>(_ items: [PeerId: Item], value: (Item) -> Value) -> Value { projectMap(items, key: { project($0).asString }, value: value) }
func project(_ value: MessageReadStats) -> Value {
    .record(["reactionCount": project(value.reactionCount), "peers": peers(value.peers), "readTimestamps": projectPeerMap(value.readTimestamps, value: project)])
}
func project(_ value: RecentlySearchedPeer) -> Value {
    guard let peer = value.peer.peer else { return .null }
    let record = project(EnginePeer(peer))
    guard record != .null else { return .null }
    return ["peer": record, "unreadCount": project(value.unreadCount)]
}
func project(_ value: RecentPeers) -> Value {
    switch value {
    case .disabled: return .record(["enabled": false, "peers": .list([])])
    case let .peers(items): return .record(["enabled": true, "peers": projectList(items) { project(EnginePeer($0)) }])
    }
}
func project(_ value: ResolvePeerResult) -> Value {
    switch value {
    case .progress: return .record(["status": "loading"])
    case let .result(peer): return .record(["status": "ready", "peer": projectOptional(peer, project)])
    }
}
func project(_ value: AddressNameAvailability) -> Value {
    switch value {
    case .available: return "available"
    case .invalid: return "invalid"
    case .taken: return "taken"
    case .purchaseAvailable: return "purchaseAvailable"
    }
}
func project(_ value: AddressNameValidationStatus) -> Value {
    switch value {
    case .checking: return "checking"
    case .invalidFormat: return "invalid"
    case let .availability(availability): return project(availability)
    }
}
func project(_ value: BotUsernameAvailability) -> Value {
    switch value {
    case .available: return "available"
    case .invalid: return "invalid"
    case .taken: return "taken"
    case .purchaseAvailable: return "purchaseAvailable"
    case .suffixNotAllowed: return "suffixNotAllowed"
    case .premiumRequired: return "premiumRequired"
    case .suffixLimitExceeded: return "suffixLimitExceeded"
    }
}
func project(_ value: ChannelAddressNameAssignmentAvailability) -> Value {
    switch value {
    case .available: return "available"
    case .unknown: return "unknown"
    case .addressNameLimitReached: return "limitReached"
    }
}
func project(_ value: PeerSpecificServerProvidedSuggestion) -> Value { .string(value.rawValue) }
func project(_ value: StarGift.UniqueGift.Attribute) -> Value {
    switch value {
    case let .model(name, file, rarity, crafted): return .record(["kind": "model", "name": project(name), "file": project(file),
                        "rarityPermille": project(rarity.permilleValue), "crafted": .bool(crafted)])
    case let .pattern(name, file, rarity): return .record(["kind": "pattern", "name": project(name), "file": project(file), "rarityPermille": project(rarity.permilleValue)])
    case let .backdrop(name, id, inner, outer, pattern, text, rarity): return .record(["kind": "backdrop", "name": project(name), "id": project(id),
                        "innerColor": project(inner), "outerColor": project(outer), "patternColor": project(pattern),
                        "textColor": project(text), "rarityPermille": project(rarity.permilleValue)])
    case .originalInfo: return .null
    }
}
