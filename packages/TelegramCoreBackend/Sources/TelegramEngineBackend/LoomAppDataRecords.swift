import LoomApp
import LoomTelegramAPI
import PeerDisplayName
import TelegramContext
import TelegramCore
import TelegramUtils

extension LoomAppDataAccountBackend {
    public static func topicId(_ item: EngineChatList.Item) -> Int64 {
        switch item.id {
        case let .forum(thread): return thread
        case let .chatList(peer): return peer.toInt64()
        }
    }

    public static func topicSnapshot(_ items: [EngineChatList.Item], peer: EngineRawPeer?, monochrome: Bool, title: (EngineRawPeer) -> String, pin: (EngineChatList.Item) -> UInt16?,
                                     media: (EngineChatList.Item, Int64) -> String?) -> LoomRecord {
        let flags = (peer as? TelegramUser)?.botInfo?.flags
        let rows = items.enumerated().map { index, item in
            let id = topicId(item)
            return LoomAppData.topic(id: id, key: String(describing: item.id), index: index + 1, title: item.threadData?.info.title,
                                     peerTitle: item.renderedPeer.chatMainPeer.map { title($0._asPeer()) } ?? "", media: media(item, id),
                                     pinnedIndex: pin(item).map(Int.init), closed: item.threadData?.isClosed == true,
                                     muted: item.isMuted, unreadCount: Int(item.readCounters?.count ?? 0), monochrome: monochrome)
        }
        return LoomAppData.topicSnapshot(ready: true, items: rows, hasForum: flags?.contains(.hasForum) == true,
            forumManagedByUser: flags?.contains(.forumManagedByUser) == true, sidebar: flags?.contains(.displayForumAsSidebar) == true, newTopicId: EngineRawMessage.newTopicThreadId)
    }

    public static func ban(_ participant: ChannelParticipant?, visible: (EnginePeer.Id) -> Bool) -> Value {
        guard case let .member(_, _, _, info?, _, _) = participant else { return .null }
        return .record(["flags": .integer(info.rights.flags.rawValue), "until": .integer(info.rights.untilDate),
                        "by": visible(info.restrictedBy) ? .peerKey(info.restrictedBy) : .null, "at": .integer(info.timestamp)])
    }
}

public extension EnginePeer.Id { var avatarName: String { "peer:\(toInt64())" } }
public extension TelegramMediaFile { var stickerName: String { "sticker:\(fileId.id)" } }

public struct LoomAppDataRecords {
    let accountPeerId: EnginePeer.Id
    var entityRecords: ([MessageTextEntity], [EngineMedia.Id: EngineRawMedia]) -> Value = { _, _ in .list([]) }
    public init(accountPeerId: EnginePeer.Id, entityRecords: @escaping ([MessageTextEntity], [EngineMedia.Id: EngineRawMedia]) -> Value = { _, _ in .list([]) }) {
        (self.accountPeerId, self.entityRecords) = (accountPeerId, entityRecords)
    }
    static func peerId(_ value: Value) -> EnginePeer.Id? { peerId(value.text) }
    static func peerId(_ value: String) -> EnginePeer.Id? {
        guard let packed = Int64(value), (0..<(1 << 59)).contains(packed) else { return nil }
        return EnginePeer.Id(packed)
    }
    static func stickerPack(_ info: StickerPackCollectionInfo, topItem: StickerPackItem?, stored: Int32, installed: Bool?, files: inout [TelegramMediaFile]) -> Value {
        var thumbnailName = ""
        if let file = info.thumbnailFile(topItem: topItem) {
            files.append(file)
            thumbnailName = file.stickerName
        }
        var fields: [String: Value] = [
            "id": .string(String(info.id.id)),
            "kind": .string(info.kind),
            "title": .string(info.title),
            "shortName": .string(info.shortName),
            "count": .int(Int(info.count == 0 ? stored : info.count)),
            "stored": .int(Int(stored)),
            "thumbnail": .string(thumbnailName),
            "official": .bool(info.flags.contains(.isOfficial)),
        ]
        if let installed { fields["installed"] = .bool(installed) }
        return .record(LoomRecord(fields))
    }

    public func peer(_ peer: EnginePeer, presence: EnginePeer.Presence?, contact: Bool = false, enrich: (inout LoomRecord) -> Void = { _ in }) -> Value {
        var kind = "user", firstName = "", lastName = "", title = "", phone = "", isUser = false, deleted = false, directMessages = false, paidMessageStars: Value = .null
        var monoforumId: Value = .null
        switch peer {
        case let .user(user):
            (isUser, kind, firstName, lastName) = (true, user.botInfo == nil ? "user" : "bot", user.firstName ?? "", user.lastName ?? "")
            deleted = user.firstName == nil && user.lastName == nil
            (title, phone) = (PeerDisplayRule.named(user), user.phone ?? "")
        case let .legacyGroup(group): (kind, title) = ("group", PeerDisplayRule.named(group))
        case let .channel(channel): (kind, title, directMessages) = ("group", PeerDisplayRule.named(channel), channel.linkedMonoforumId != nil)
            if case let .broadcast(info) = channel.info { (kind, directMessages) = ("channel", directMessages && info.flags.contains(.hasMonoforum)) }
            paidMessageStars = channel.sendPaidMessageStars.map { .integer($0.value) } ?? .null
            monoforumId = channel.linkedMonoforumId.map { .peerKey($0) } ?? .null
        case let .community(community): (kind, title) = ("community", PeerDisplayRule.named(community))
        case .secretChat: (kind, title) = ("secret", PeerDisplayRule.named(peer._asPeer()))
        }
        let usernames = peer.usernames.filter { $0.flags.contains(.isActive) }.map { Value.string($0.username) }
        var fields: LoomRecord = ["avatar": .string(peer.id.avatarName), "directMessages": .bool(directMessages), "paidMessageStars": paidMessageStars,
                                  "deleted": .bool(deleted), "emojiStatus": .bool(peer.emojiStatus != nil),
                                  "fake": .bool(peer.isFake), "firstName": .string(firstName), "id": .peerKey(peer.id),
                                  "isSelf": .bool(peer.id == accountPeerId), "kind": .string(kind), "lastName": .string(lastName),
                                  "monoforumId": monoforumId, "phone": .string(phone), "photo": .bool(peer.largeProfileImage != nil),
                                  "premium": .bool(peer.isPremium), "presence": isUser ? LoomAppDataRecords.presence(presence) : .null,
                                  "scam": .bool(peer.isScam), "title": .string(title), "username": .string(peer.addressName ?? ""),
                                  "usernames": .list(usernames), "verificationIcon": .bool(peer.verificationIconFileId != nil), "verified": .bool(peer.isVerified)]
        enrich(&fields)
        if contact {
            let raw = peer._asPeer(), status = raw.emojiStatus
            fields["hasEmojiStatus"] = .bool(status != nil)
            fields["hasVerificationIcon"] = .bool(raw.verificationIconFileId != nil)
            fields["emojiStatusId"] = status.map { .string(String($0.fileId)) } ?? .null
            fields["verificationIconId"] = raw.verificationIconFileId.map { .string(String($0)) } ?? .null
            if status != nil || raw.verificationIconFileId != nil { fields["liteEmoji"] = .bool(isLite(.emoji)) }
            if case let .starGift(_, _, _, _, _, innerColor, _, _, _)? = status?.content { fields["emojiStatusGiftColor"] = .int(Int(innerColor)) }
            if presence == nil { fields["presence"] = .null }
        }
        return .record(fields)
    }
    func banned(_ page: LoomAppDataAccountHooks.MemberPage, limit: Int, visible: (EnginePeer.Id) -> Bool) -> Value {
        .record(["loading": .bool(page.loading), "more": .bool(limit < LoomAppData.maxPeerList && (page.more || page.participants.count > limit)),
            "members": .list(page.participants.prefix(limit).compactMap { item in
                guard visible(item.peer.id) else { return nil }
                var invitedAt: Value = .null, ban: ChannelParticipantBannedInfo?
                if case let .member(_, date, _, info, _, _) = item.participant { (invitedAt, ban) = (.int(Int(date)), info) }
                let author = ban.flatMap { visible($0.restrictedBy) ? item.peers[$0.restrictedBy] : nil }
                var botAccess: Value = .null
                if case let .user(user) = item.peer, let botInfo = user.botInfo { botAccess = .bool(botInfo.flags.contains(.hasAccessToChatHistory)) }
                return [ "peer": peer(item.peer, presence: item.presences[item.peer.id].map(EnginePeer.Presence.init)),
                    "bannedBy": author.map { peer($0, presence: nil) } ?? .null, "blocked": .bool(ban?.rights.flags.contains(.banReadMessages) == true),
                    "botAccess": botAccess, "invitedAt": invitedAt, "ban": LoomAppDataAccountBackend.ban(item.participant, visible: visible)]
            })])
    }
    static func forum(_ peer: EnginePeer?) -> Value {
        var channel: Value = .null, legacy = false, migration: Value = .null
        switch peer {
        case let .channel(value)?:
            channel = .record(["isForum": .bool(value.flags.contains(.isForum)), "displayForumAsSidebar": .bool(value.flags.contains(.displayForumAsSidebar)),
                "displayForumAsTabs": .bool(value.flags.contains(.displayForumAsTabs)), "canManageTopics": .bool(value.hasPermission(.manageTopics))])
        case let .legacyGroup(group)?: (legacy, migration) = (true, group.migrationReference.map { .peerKey($0.peerId) } ?? .null)
        default: break
        }
        return .record(["ready": true, "channel": channel, "legacy": .bool(legacy), "migrationId": migration])
    }
    static func permissions(_ peer: EnginePeer?) -> Value {
        let defaults: TelegramChatBannedRights?
        var isForum = false, isGroup = false, isChannel = false, canBan = false
        switch peer {
        case let .channel(channel)?: (defaults, isChannel, canBan) = (channel.defaultBannedRights, true, channel.hasPermission(.banMembers))
            isForum = channel.flags.contains(.isForum)
            if case .group = channel.info { isGroup = true }
        case let .legacyGroup(group)?: (defaults, isGroup) = (group.defaultBannedRights, true)
        case nil: return .null
        default: defaults = nil
        }
        return [ "defaults": defaults.map { .integer($0.flags.rawValue) } ?? .null,
            "isForum": .bool(isForum), "isGroup": .bool(isGroup), "isChannel": .bool(isChannel), "canBan": .bool(canBan)]
    }
    static func usernameItems(_ names: [TelegramPeerUsername]) -> Value {
        .list(names.map { item in
            ["username": .string(item.username), "active": .bool(item.flags.contains(.isActive)), "editable": .bool(item.flags.contains(.isEditable))]
        })
    }
    static func usernames(_ peer: EnginePeer) -> Value {
        ["username": .optionalString(peer.addressName), "items": usernameItems(peer.usernames)]
    }
    static func starRating(_ data: CachedUserData?) -> Value {
        guard let data, let rating = data.starRating else { return .null }
        let pending = data.pendingStarRating
        return [ "level": .integer(rating.level), "stars": .integer(rating.stars),
            "currentLevelStars": .integer(rating.currentLevelStars), "nextLevelStars": .optionalInt(rating.nextLevelStars),
            "pendingStars": pending.map { .integer($0.rating.stars) } ?? .null, "pendingAt": pending.map { .integer($0.timestamp) } ?? .null]
    }
    static func secretChat(_ peer: EnginePeer?, fingerprint: SecretChatKeyFingerprint?) -> Value {
        guard case let .secretChat(chat)? = peer else { return .null }
        return [ "id": .peerKey(chat.id), "userId": .peerKey(chat.regularPeerId), "sha1": fingerprint.map { .list($0.sha1.data().map { .int(Int($0)) }) } ?? .null,
            "sha256": fingerprint.map { .list($0.sha256.data().map { .int(Int($0)) }) } ?? .null]
    }
    static func presence(_ presence: EnginePeer.Presence?) -> Value { UserPresenceFacts.record(presence?._asPresence()) }
    static func timer(_ cachedData: EngineCachedPeerData?) -> Int32? {
        guard case let .known(value)? = (cachedData as? CachedUserData)?.autoremoveTimeout ?? (cachedData as? CachedGroupData)?.autoremoveTimeout ?? (cachedData as? CachedChannelData)?.autoremoveTimeout else { return nil }
        return value?.peerValue
    }
    static func chatRules(_ peer: EnginePeer?, cachedData: EngineCachedPeerData?, limits: EngineConfiguration.Limits, accountPeerId: EnginePeer.Id) -> [String: Value] {
        var canSetAutoremove = false, canClearHistory = false, canClearForEveryone = false
        switch peer {
        case .secretChat: (canSetAutoremove, canClearHistory) = (true, true)
        case let .user(user): (canSetAutoremove, canClearHistory) = (user.botInfo == nil, true)
            canClearForEveryone = user.id != accountPeerId && user.botInfo == nil && limits.maxMessageRevokeIntervalInPrivateChats == EngineConfiguration.Limits.timeIntervalForever
        case .legacyGroup: (canSetAutoremove, canClearHistory) = (true, true)
        case let .channel(channel):
            canSetAutoremove = !channel.flags.contains(.isMonoforum) && (channel.flags.contains(.isCreator) || channel.adminRights?.rights.contains(.canDeleteMessages) == true)
            if case .group = channel.info { canClearHistory = channel.addressName == nil && !channel.flags.contains(.hasGeo) }
        case .community, nil: break
        }
        return [ "autoremoveTimeout": timer(cachedData).map { .integer($0) } ?? .null, "canSetAutoremove": .bool(canSetAutoremove), "canClearHistory": .bool(canClearHistory),
            "canClearForEveryone": .bool(canClearForEveryone)]
    }
    func chat(peer: EnginePeer, pinned: Bool, counters: EnginePeerReadCounters?, muted: Bool, top: EngineRawMessage?) -> Value {
        [ "id": .peerKey(peer.id), "peer": self.peer(peer, presence: nil), "pinned": .bool(pinned), "unread": .int(Int(counters?.count ?? 0)),
            "markedUnread": .bool(counters?.markedUnread ?? false), "muted": .bool(muted),
            "date": .int(Int(top?.timestamp ?? 0)), "text": .string(top.map { String($0.text.prefix(512)) } ?? "")]
    }
    func message(_ engineMessage: EngineMessage) -> Value {
        let message = engineMessage._asMessage()
        var editDate = 0, replyTo = 0, views: Value = .null
        for attribute in message.attributes {
            if let edited = attribute as? EditedMessageAttribute { editDate = Int(edited.date) }
            if let reply = attribute as? ReplyMessageAttribute { replyTo = Int(reply.messageId.id) }
            if let count = attribute as? ViewCountMessageAttribute { views = .int(count.count) }
        }
        return [ "id": .integer(message.id.id), "peerId": .peerKey(message.id.peerId),
            "authorId": .string(message.author.map { String($0.id.toInt64()) } ?? ""), "date": .integer(message.timestamp),
            "editDate": .int(editDate), "text": .string(message.text), "entities": entityRecords(message.textEntitiesAttribute?.entities ?? [], message.associatedMedia),
            "factCheck": factCheck(message), "outgoing": .bool(!message.flags.contains(.Incoming)),
            "media": .string(LoomAppDataRecords.mediaKind(message.media)),
            "location": (message.media.first as? TelegramMediaMap).map { .record(["latitude": .double($0.latitude), "longitude": .double($0.longitude)]) } ?? .null,
            "replyTo": .int(replyTo), "forwarded": .bool(message.forwardInfo != nil), "views": views]
    }
    private func factCheck(_ message: EngineRawMessage) -> Value {
        guard case let .Loaded(text, entities, _)? = message.factCheckAttribute?.content else { return .null }
        return ["text": .string(text), "entities": entityRecords(entities, message.associatedMedia)]
    }
    static func mediaKind(_ media: [EngineRawMedia]) -> String {
        for item in media {
            switch item {
            case is TelegramMediaImage: return "photo"
            case let file as TelegramMediaFile:
                if file.isSticker || file.isAnimatedSticker { return "sticker" }
                if file.isAnimated { return "gif" }
                if file.isVoice { return "voice" }
                if file.isMusic { return "audio" }
                if file.isVideo || file.isInstantVideo { return "video" }
                return "file"
            case is TelegramMediaPoll: return "poll"
            case is TelegramMediaMap: return "location"
            case is TelegramMediaContact: return "contact"
            case is TelegramMediaStory: return "story"
            case is TelegramMediaWebpage: continue
            default: return "other"
            }
        }
        return ""
    }
    func folder(_ filter: ChatListFilter, isVisible: (EnginePeer.Id) -> Bool) -> Value? {
        guard case let .filter(id, title, emoticon, data) = filter else { return nil }
        return [ "id": .int(Int(id)), "title": .string(title.text), "emoticon": .string(emoticon ?? ""),
            "chats": .int(data.includePeers.peers.filter(isVisible).count), "shared": .bool(data.isShared)]
    }
    func limits(_ limits: EngineConfiguration.UserLimits) -> Value {
        ["pinnedChats": .integer(limits.maxPinnedChatCount), "pinnedArchivedChats": .integer(limits.maxArchivedPinnedChatCount),
            "pinnedSavedChats": .integer(limits.maxPinnedSavedChatCount), "channels": .integer(limits.maxChannelsCount),
            "publicLinks": .integer(limits.maxPublicLinksCount), "savedGifs": .integer(limits.maxSavedGifCount),
            "favedStickers": .integer(limits.maxFavedStickerCount), "folders": .integer(limits.maxFoldersCount),
            "folderChats": .integer(limits.maxFolderChatsCount), "captionLength": .integer(limits.maxCaptionLength),
            "aboutLength": .integer(limits.maxAboutLength), "uploadParts": .integer(limits.maxUploadFileParts),
            "reactionsPerMessage": .integer(limits.maxReactionsPerMessage),
            "sharedFolderLinks": .integer(limits.maxSharedFolderInviteLinks), "sharedFolders": .integer(limits.maxSharedFolderJoin),
            "storyCaptionLength": .integer(limits.maxStoryCaptionLength),
            "expiringStories": .integer(limits.maxExpiringStoriesCount), "storiesWeekly": .integer(limits.maxStoriesWeeklyCount)]
    }
    static func country(_ country: Country, flag: String) -> Value {
        .record(["id": .string(country.id), "name": .string(country.name), "localizedName": .optionalString(country.localizedName), "hidden": .bool(country.hidden),
            "flag": .string(country.hidden ? "" : flag), "countryCodes": .list(country.countryCodes.map { code in
                .record(["code": .string(code.code), "patterns": .list(code.patterns.map(Value.string)), "prefixes": .list(code.prefixes.map(Value.string))])
            })])
    }
    static func json(_ value: Any?, depth: Int) -> Value {
        guard depth < 8, let value else { return .null }
        switch value {
        case let flag as Bool: return .bool(flag)
        case let double as Double:
            if double.isFinite, double.rounded() == double, abs(double) < 9.0e15 { return .int(Int(double)) }
            return double.isFinite ? .double(double) : .null
        case let text as String: return .string(String(text.prefix(4096)))
        case let list as [Any]: return .list(list.prefix(256).map { json($0, depth: depth + 1) })
        case let record as [String: Any]:
            var fields: [String: Value] = [:]
            for (key, item) in record.prefix(256) { fields[key] = json(item, depth: depth + 1) }
            return .record(fields)
        default: return .null
        }
    }
}

enum LoomChatPosition {
    static func token(_ index: EngineChatListIndex, folder: Int32) -> String {
        let message = index.messageIndex
        return "\(folder):\(index.pinningIndex.map(Int.init) ?? -1):\(message.id.peerId.toInt64()):\(message.id.namespace):\(message.id.id):\(message.timestamp)"
    }
    static func index(_ token: String, folder: Int32) -> EngineChatListIndex? {
        let fields = token.split(separator: ":", omittingEmptySubsequences: false)
        guard fields.count == 6, Int32(fields[0]) == folder, let pin = Int(fields[1]), (-1...Int(UInt16.max)).contains(pin),
              let peer = Int64(fields[2]), (0..<(1 << 59)).contains(peer), let namespace = Int32(fields[3]), (0...127).contains(namespace),
              let id = Int32(fields[4]), let timestamp = Int32(fields[5]), timestamp >= 0 else { return nil }
        let message = EngineMessage.Id(peerId: EnginePeer.Id(peer), namespace: namespace, id: id)
        return EngineChatListIndex(pinningIndex: UInt16(exactly: pin), messageIndex: EngineMessage.Index(id: message, timestamp: timestamp))
    }
}
