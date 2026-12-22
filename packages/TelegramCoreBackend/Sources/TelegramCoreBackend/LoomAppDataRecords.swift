import Foundation
import InAppSettings
import LoomCore
import LoomTelegramAPI
import Postbox
import TelegramCore

extension Value {
    static func optionalString(_ value: String?) -> Value { value.map(Value.string) ?? .null }
    static func integer<T: BinaryInteger>(_ value: T) -> Value { .int(Int(value)) }
    static func optionalInt<T: BinaryInteger>(_ value: T?) -> Value { value.map(integer) ?? .null }
    static func peerKey(_ id: PeerId) -> Value { .string(String(id.toInt64())) }
}

extension LoomAppDataAccountBackend {
    static func topicId(_ item: EngineChatList.Item) -> Int64 {
        switch item.id {
        case let .forum(thread): return thread
        case let .chatList(peer): return peer.toInt64()
        }
    }

    public static func topicSnapshot(_ items: [EngineChatList.Item], peer: Peer?, monochrome: Bool, title: (Peer) -> String, pin: (EngineChatList.Item) -> UInt16?,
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
            forumManagedByUser: flags?.contains(.forumManagedByUser) == true, sidebar: flags?.contains(.displayForumAsSidebar) == true, newTopicId: Message.newTopicThreadId)
    }

    public static func ban(_ participant: ChannelParticipant?, visible: (PeerId) -> Bool) -> Value {
        guard case let .member(_, _, _, info?, _, _) = participant else { return .null }
        return .record(["flags": .integer(info.rights.flags.rawValue), "until": .integer(info.rights.untilDate),
                        "by": visible(info.restrictedBy) ? .peerKey(info.restrictedBy) : .null, "at": .integer(info.timestamp)])
    }
}

struct LoomAppDataRecords {
    let accountPeerId: PeerId, avatarName: (PeerId) -> String
    var entityRecords: ([MessageTextEntity], [MediaId: Media]) -> Value = { _, _ in .list([]) }
    static func peerId(_ value: Value) -> PeerId? { peerId(value.text) }
    static func peerId(_ value: String) -> PeerId? {
        guard let packed = Int64(value), (0..<(1 << 59)).contains(packed) else { return nil }
        return PeerId(packed)
    }
    static func languages(_ list: LocalizationListState, _ settings: BaseApplicationSettings, _ catalog: LoomLanguageCatalog, premium: Bool, rtl: Bool) -> Value {
        let packs: ([LocalizationInfo]) -> [Value] = { $0.map { LoomAppData.languagePack(code: $0.languageCode, title: $0.title, localized: $0.localizedTitle) } }
        return LoomAppData.languagesList(current: catalog.current, baseLanguage: catalog.base, saved: packs(list.availableSavedLocalizations),
            official: packs(list.availableOfficialLocalizations), translateChats: settings.translateChats, premium: premium,
            rightToLeftLanguage: catalog.rtl, rightToLeftInterface: rtl, ignoredCodes: settings.doNotTranslate.sorted(),
            translationLanguages: catalog.translations.map { LoomAppData.translationLanguage(language: $0.0, codes: $0.1, localizationKey: $0.2) })
    }
    func namedPeer(_ peer: EnginePeer, id: Int64, fields: [String: Value] = [:]) -> Value { Self.peerName(peer, id: id, avatar: avatarName(peer.id), fields: fields) }
    static func name(_ peer: EnginePeer?) -> Value { peer.map { peerName($0, id: $0.id.toInt64(), avatar: nil, fields: [:]) } ?? .null }
    private static func peerName(_ peer: EnginePeer, id: Int64, avatar: String?, fields: [String: Value]) -> Value {
        var result = fields
        result["id"] = .string(String(id))
        if let avatar { result["avatar"] = .string(avatar) }
        switch peer {
        case let .user(user):
            let details: [String: Value] = ["firstName": .optionalString(user.firstName), "lastName": .optionalString(user.lastName),
                                            "phone": .optionalString(user.phone), "anonymous": .bool(user.id.isAnonymousSavedMessages)]
            if avatar != nil { result["user"] = .record(details) } else {
                result["user"] = true
                result.merge(details) { _, value in value }
            }
        case let .channel(channel): result["title"] = .string(channel.title)
        case let .legacyGroup(group): result["title"] = .string(group.title)
        case let .community(community): result["title"] = .string(community.title)
        case .secretChat: break
        }
        return .record(result)
    }
    func peer(_ peer: EnginePeer, presence: EnginePeer.Presence?, contact: Bool = false, enrich: (inout LoomRecord) -> Void = { _ in }) -> Value {
        var kind = "user", firstName = "", lastName = "", title = "", phone = "", isUser = false, directMessages = false, paidMessageStars: Value = .null
        var monoforumId: Value = .null
        switch peer {
        case let .user(user):
            (isUser, kind, firstName, lastName) = (true, user.botInfo == nil ? "user" : "bot", user.firstName ?? "", user.lastName ?? "")
            (title, phone) = ([firstName, lastName].filter { !$0.isEmpty }.joined(separator: " "), user.phone ?? "")
        case let .legacyGroup(group): (kind, title) = ("group", group.title)
        case let .channel(channel): (kind, title, directMessages) = ("group", channel.title, channel.linkedMonoforumId != nil)
            if case let .broadcast(info) = channel.info { (kind, directMessages) = ("channel", directMessages && info.flags.contains(.hasMonoforum)) }
            paidMessageStars = channel.sendPaidMessageStars.map { .integer($0.value) } ?? .null
            monoforumId = channel.linkedMonoforumId.map { .peerKey($0) } ?? .null
        case let .community(community): (kind, title) = ("community", community.title)
        case .secretChat: kind = "secret"
        }
        let usernames = peer.usernames.filter { $0.flags.contains(.isActive) }.map { Value.string($0.username) }
        var fields: LoomRecord = ["avatar": .string(avatarName(peer.id)), "directMessages": .bool(directMessages), "paidMessageStars": paidMessageStars,
                                  "deleted": .bool(isUser && firstName.isEmpty && lastName.isEmpty), "emojiStatus": .bool(peer.emojiStatus != nil),
                                  "fake": .bool(peer.isFake), "firstName": .string(firstName), "id": .peerKey(peer.id),
                                  "isSelf": .bool(peer.id == accountPeerId), "kind": .string(kind), "lastName": .string(lastName),
                                  "monoforumId": monoforumId, "phone": .string(phone), "photo": .bool(peer.largeProfileImage != nil),
                                  "premium": .bool(peer.isPremium), "presence": isUser ? LoomAppDataRecords.presence(presence) : .null,
                                  "scam": .bool(peer.isScam), "title": .string(title), "username": .string(peer.addressName ?? ""),
                                  "usernames": .list(usernames), "verificationIcon": .bool(peer.verificationIconFileId != nil), "verified": .bool(peer.isVerified)]
        enrich(&fields)
        if contact {
            fields["hasEmojiStatus"] = .bool(peer._asPeer().emojiStatus != nil)
            fields["hasVerificationIcon"] = .bool(peer._asPeer().verificationIconFileId != nil)
            if presence == nil { fields["presence"] = .null }
        }
        return .record(fields)
    }
    private static let communityFlags: [String: TelegramChatAdminRightsFlags] = [
        "changeInfo": .canChangeInfo, "manageLinkedPeers": .canManageLinkedPeers, "banUsers": .canBanUsers, "addAdmins": .canAddAdmins]
    static func communityRights(_ value: Value) -> TelegramChatAdminRights? {
        guard case let .record(fields) = value else { return nil }
        var flags = TelegramChatAdminRightsFlags()
        for (key, flag) in communityFlags where fields[key] == true { flags.insert(flag) }
        return TelegramChatAdminRights(rights: flags)
    }
    func admins(_ peer: EnginePeer?, page: LoomAppDataAccountHooks.MemberPage, limit: Int, visible: (PeerId) -> Bool) -> Value {
        let canAdd: Bool = if case let .community(community)? = peer { community.hasPermission(.changeInfo) } else { false }
        var roles: [String: Value] = [:], ids: [Value] = []
        for item in page.participants.prefix(limit) where visible(item.peer.id) {
            let id = String(item.peer.id.toInt64()), owner: Bool, info: ChannelParticipantAdminInfo?
            switch item.participant {
            case .creator: (owner, info) = (true, nil)
            case let .member(_, _, admin, _, _, _): (owner, info) = (false, admin)
            }
            let promoter = info.flatMap { visible($0.promotedBy) ? item.peers[$0.promotedBy] : nil }
            ids.append(.string(id))
            roles[id] = .record(["creator": .bool(owner), "promoter": promoter.map { self.peer($0, presence: nil) } ?? .null,
                "rights": info.map { admin in .record(Self.communityFlags.mapValues { .bool(admin.rights.rights.contains($0)) }) } ?? .null])
        }
        return [ "canAdd": .bool(canAdd), "loaded": .bool(!page.loading || !page.participants.isEmpty),
            "loading": .bool(page.loading), "more": .bool(limit < LoomAppData.maxPeerList && (page.more || page.participants.count > limit)),
            "ids": .list(ids), "roles": .record(roles)]
    }
    func banned(_ page: LoomAppDataAccountHooks.MemberPage, limit: Int, visible: (PeerId) -> Bool) -> Value {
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
    static func moderation(_ peer: Peer?, cachedData: CachedPeerData?, maxMembers: Int, maxStars: Int, commissionPermille: Int) -> Value {
        let channel = peer as? TelegramChannel, defaults: TelegramChatBannedRights?
        if let channel, cachedData is CachedChannelData { defaults = channel.defaultBannedRights } else if let group = peer as? TelegramGroup, cachedData is CachedGroupData {
            defaults = group.defaultBannedRights
        } else { defaults = nil }
        guard let peer, let defaults else { return .null }
        var fields: [String: Value] = ["kind": .string(channel != nil ? "channel" : "group"), "isForum": .bool(channel?.flags.contains(.isForum) == true),
            "isPublic": .bool(peer.addressName != nil), "defaultFlags": .integer(defaults.flags.rawValue),
            "maxStars": .int(maxStars), "commissionPermille": .int(commissionPermille)]
        if let channel, let cached = cachedData as? CachedChannelData {
            fields["gigagroup"] = .bool(channel.flags.contains(.isGigagroup))
            fields["isCreator"] = .bool(channel.flags.contains(.isCreator))
            fields["memberCount"] = .optionalInt(cached.participantsSummary.memberCount)
            fields["maxSupergroupMembers"] = .int(maxMembers)
            fields["paidMessagesAvailable"] = .bool(cached.flags.contains(.paidMessagesAvailable))
            fields["price"] = channel.sendPaidMessageStars.map { .integer($0.value) } ?? .null
            fields["slowMode"] = .int(Int(cached.slowModeTimeout ?? 0))
            fields["boosters"] = .optionalInt(cached.boostsToUnrestrict)
            fields["kickedCount"] = .optionalInt(cached.participantsSummary.kickedCount)
        }
        return .record(fields)
    }
    static func usernames(_ peer: EnginePeer) -> Value {
        .record(["username": .optionalString(peer.addressName), "items": .list(peer.usernames.map { item in
                .record(["username": .string(item.username), "active": .bool(item.flags.contains(.isActive)), "editable": .bool(item.flags.contains(.isEditable))])
            })])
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
    static func presence(_ presence: EnginePeer.Presence?) -> Value {
        guard let presence else { return .record(["status": "longAgo", "at": 0]) }
        let status: String
        var at = Int(presence.lastActivity)
        switch presence.status {
        case let .present(until): (status, at) = (until >= Int32(Date().timeIntervalSince1970) ? "online" : "offline", Int(until))
        case let .recently(hidden):
            status = "recently"
            if hidden { at = 0 }
        case let .lastWeek(hidden):
            status = "lastWeek"
            if hidden { at = 0 }
        case let .lastMonth(hidden):
            status = "lastMonth"
            if hidden { at = 0 }
        case .longTimeAgo: status = "longAgo"
        }
        return ["status": .string(status), "at": .int(at)]
    }
    static func chatRules(_ peer: EnginePeer?, cachedData: EngineCachedPeerData?, limits: EngineConfiguration.Limits, accountPeerId: PeerId) -> [String: Value] {
        var timeout: Value = .null
        if case let .known(value)? = (cachedData as? CachedUserData)?.autoremoveTimeout ?? (cachedData as? CachedGroupData)?.autoremoveTimeout ?? (cachedData as? CachedChannelData)?.autoremoveTimeout {
            timeout = value.map { .integer($0.peerValue) } ?? .null
        }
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
        return [ "autoremoveTimeout": timeout, "canSetAutoremove": .bool(canSetAutoremove), "canClearHistory": .bool(canClearHistory),
            "canClearForEveryone": .bool(canClearForEveryone)]
    }
    func chat(_ data: ChatListEntry.MessageEntryData, peer: EnginePeer) -> Value {
        let counters = data.readState.map { EnginePeerReadCounters(state: $0) }, top = data.messages.first
        return [ "id": .peerKey(peer.id), "peer": self.peer(peer, presence: nil), "pinned": .bool(data.index.pinningIndex != nil), "unread": .int(Int(counters?.count ?? 0)),
            "markedUnread": .bool(counters?.markedUnread ?? false), "muted": .bool(data.isRemovedFromTotalUnreadCount),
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
    private func factCheck(_ message: Message) -> Value {
        guard case let .Loaded(text, entities, _)? = message.factCheckAttribute?.content else { return .null }
        return ["text": .string(text), "entities": entityRecords(entities, message.associatedMedia)]
    }
    static func mediaKind(_ media: [Media]) -> String {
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
    func folder(_ filter: ChatListFilter, isVisible: (PeerId) -> Bool) -> Value? {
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
    static func networkUsage(since: Int32, wifi: [(String, NetworkUsageStatsDirectionsEntry)]) -> Value {
        ["ready": true, "since": .int(Int(since)),
            "items": .list(wifi.map { id, bytes in .record(["id": .string(id), "incoming": .integer(bytes.incoming), "outgoing": .integer(bytes.outgoing)]) })]
    }
    static func country(_ country: Country, flag: String) -> Value {
        .record(["id": .string(country.id), "name": .string(country.name), "localizedName": .optionalString(country.localizedName), "hidden": .bool(country.hidden),
            "flag": .string(country.hidden ? "" : flag), "countryCodes": .list(country.countryCodes.map { code in
                .record(["code": .string(code.code), "patterns": .list(code.patterns.map(Value.string)), "prefixes": .list(code.prefixes.map(Value.string))])
            })])
    }
    static func stickerPackThumbnail(_ info: StickerPackCollectionInfo, topItem: StickerPackItem?, preview: Bool = false) -> TelegramMediaFile? {
        guard let thumbnail = info.thumbnail else { return topItem?.file._parse() }
        return TelegramMediaFile(fileId: MediaId(namespace: 0, id: info.id.id), partialReference: nil, resource: thumbnail.resource,
            previewRepresentations: [thumbnail], videoThumbnails: [], immediateThumbnailData: preview ? info.immediateThumbnailData : nil,
            mimeType: thumbnail.typeHint == .video ? "video/webm" : "application/x-tgsticker", size: nil,
            attributes: [.FileName(fileName: preview && thumbnail.typeHint == .video ? "webm-preview" : "sticker.tgs"), .Sticker(displayText: "", packReference: .id(id: info.id.id, accessHash: info.accessHash), maskData: nil)],
            alternativeRepresentations: [])
    }
    static func stickerPack(_ info: StickerPackCollectionInfo, topItem: StickerPackItem?, stored: Int32, installed: Bool?, name: (TelegramMediaFile) -> String, files: inout [TelegramMediaFile]) -> Value {
        var thumbnail = ""
        if let file = stickerPackThumbnail(info, topItem: topItem) {
            files.append(file)
            thumbnail = name(file)
        }
        var fields: [String: Value] = ["id": .string(String(info.id.id)), "title": .string(info.title), "shortName": .string(info.shortName),
            "count": .int(Int(info.count == 0 ? stored : info.count)), "stored": .int(Int(stored)), "thumbnail": .string(thumbnail),
            "official": .bool(info.flags.contains(.isOfficial))]
        if let installed { fields["installed"] = .bool(installed) }
        return .record(fields)
    }
    static func json(_ value: Any?, depth: Int) -> Value {
        guard depth < 8, let value else { return .null }
        switch value {
        case let number as NSNumber:
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return .bool(number.boolValue) }
            let double = number.doubleValue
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
    static func token(_ index: ChatListIndex, folder: Int32) -> String {
        let message = index.messageIndex
        return "\(folder):\(index.pinningIndex.map(Int.init) ?? -1):\(message.id.peerId.toInt64()):\(message.id.namespace):\(message.id.id):\(message.timestamp)"
    }
    static func index(_ token: String, folder: Int32) -> ChatListIndex? {
        let fields = token.split(separator: ":", omittingEmptySubsequences: false)
        guard fields.count == 6, Int32(fields[0]) == folder, let pin = Int(fields[1]), (-1...Int(UInt16.max)).contains(pin),
              let peer = Int64(fields[2]), (0..<(1 << 59)).contains(peer), let namespace = Int32(fields[3]), (0...127).contains(namespace),
              let id = Int32(fields[4]), let timestamp = Int32(fields[5]), timestamp >= 0 else { return nil }
        let message = MessageId(peerId: PeerId(peer), namespace: namespace, id: id)
        return ChatListIndex(pinningIndex: UInt16(exactly: pin), messageIndex: MessageIndex(id: message, timestamp: timestamp))
    }
}
