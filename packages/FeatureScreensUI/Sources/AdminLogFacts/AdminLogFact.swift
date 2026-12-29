import TelegramCore

package struct EventPeer: Encodable {
    struct User: Encodable { let firstName: String?, lastName: String?, phone: String?, anonymous: Bool }
    let id: String, rawId: Int64, title: String?, username: String?, user: User?, group: Bool, creator: Bool

    package init(_ peer: EnginePeer, creator: Bool = false) {
        id = String(peer.id.toInt64())
        rawId = peer.id.id._internalGetInt64Value()
        username = peer.addressName
        self.creator = creator
        switch peer {
        case let .user(person):
            (title, group) = (nil, false)
            user = User(firstName: person.firstName, lastName: person.lastName, phone: person.phone, anonymous: person.id.isAnonymousSavedMessages)
        case let .channel(channel):
            (title, user) = (channel.title, nil)
            if case .group = channel.info { group = true } else { group = channel.flags.contains(.isGigagroup) }
        case let .legacyGroup(chat): (title, user, group) = (chat.title, nil, true)
        case let .community(chat): (title, user, group) = (chat.title, nil, false)
        case .secretChat: (title, user, group) = (nil, nil, false)
        }
    }
}

package struct AdminLogItem {
    let id: Int64, date: Int32, peerId: EnginePeer.Id, action: AdminLogEventAction, peers: [EnginePeer.Id: EngineRawPeer]

    package func message(original: String) -> EngineRawMessage? {
        switch action {
        case let .editMessage(previous, current):
            let webpage = TelegramMediaWebpage(webpageId: EngineMedia.Id(namespace: 0, id: 0), content: .Loaded(.init(url: "", displayUrl: "", hash: 0, type: "edited", websiteName: original, title: nil, text: previous.text, embedUrl: nil, embedType: nil, embedSize: nil, duration: nil, author: nil, isMediaLargeByDefault: true, imageIsVideoCover: false, image: previous.media.first as? TelegramMediaImage, file: previous.media.first as? TelegramMediaFile, story: nil, attributes: [], instantPage: nil)))
            return current.withUpdatedMedia([webpage])
        case let .deleteMessage(m), let .sendMessage(m), let .pollStopped(m), let .updatePinned(.some(m)): return channelEventLogMessageWithTimestamp(m, date)
        default: return nil
        }
    }
}

extension AdminLogItem {
    package init(_ entry: ChannelAdminEventLogEntry) {
        self.init(id: entry.event.id, date: entry.event.date, peerId: entry.event.peerId, action: entry.event.action, peers: entry.peers)
    }
}

func channelEventLogMessageWithTimestamp(_ message: EngineRawMessage, _ timestamp: Int32) -> EngineRawMessage {
    EngineRawMessage(stableId: message.stableId, stableVersion: message.stableVersion, id: message.id, globallyUniqueId: message.globallyUniqueId, groupingKey: message.groupingKey, groupInfo: message.groupInfo, threadId: message.threadId, timestamp: timestamp, flags: message.flags, tags: message.tags, globalTags: message.globalTags, localTags: message.localTags, customTags: [], forwardInfo: message.forwardInfo, author: message.author, text: message.text, attributes: message.attributes, media: message.media, peers: message.peers, associatedMessages: message.associatedMessages, associatedMessageIds: message.associatedMessageIds, associatedMedia: message.associatedMedia, associatedThreadInfo: message.associatedThreadInfo, associatedStories: message.associatedStories)
}

package struct AdminLogFact: Encodable {
    let id: String, date: Int32, actorId: String, actor: EventPeer?, kind: String
    var member: EventPeer?, author: EventPeer?, previous: EventPeer?, updated: EventPeer?
    var prevFlags: Int32?, flags: Int32?, until: Int32?, prevRank: String?, rank: String?
    var prevCreator: Bool?, creator: Bool?, prevId: String?
    var old: String?, value: String?, enabled: Bool?, seconds: Int32?, volume: Int32?, reactions: [[String: String]]?, prevLinks: [String]?, links: [String]?
    var hasMessage: Bool?, media: Bool?, hadMedia: Bool?, equalMedia: Bool?, groupCall: Bool?
    var prevColor: Int32?, color: Int32?, prevIcon: Int64?, icon: Int64?, prevClosed: Bool?, closed: Bool?, prevHidden: Bool?, hidden: Bool?

    package init(_ event: AdminLogItem, media anyMedia: (EngineRawMessage) -> EngineMedia?) {
        (id, date, actorId) = (String(event.id), event.date, String(event.peerId.toInt64()))
        func peer(_ p: EngineRawPeer?) -> EventPeer? { p.map { EventPeer(EnginePeer($0)) } }
        actor = peer(event.peers[event.peerId])
        switch event.action {
        case let .changeTitle(p, n): kind = "title"; old = p; value = n
        case let .changeAbout(p, n): kind = "about"; old = p; value = n
        case let .changeUsername(p, n): kind = "link"; old = p; value = n
        case let .changePhoto(_, n): kind = "photo"; enabled = !n.0.isEmpty
        case let .changeStickerPack(_, n): kind = "stickerPack"; enabled = n != nil
        case let .toggleInvites(v): kind = "invites"; enabled = v
        case let .toggleSignatures(v): kind = "signatures"; enabled = v
        case let .toggleSignatureProfiles(v): kind = "authorProfiles"; enabled = v
        case let .toggleAutoTranslation(v): kind = "autoTranslation"; enabled = v
        case let .changeEmojiPack(_, n): kind = "emojiPack"; enabled = n != nil
        case let .changeStatus(_, n): kind = "emojiStatus"; enabled = n != nil
        case let .changeProfileColor(p, pi, n, ni): kind = "profileColor"; prevColor = p?.rawValue; color = n?.rawValue; prevIcon = pi; icon = ni
        case let .changeUsernames(p, n): kind = "links"; prevLinks = p; links = n
        case .pollStopped: kind = "pollStopped"; hasMessage = true
        case let .participantSubscriptionExtended(_, n): kind = "subscription"
            if case let .member(_, _, _, _, _, end) = n.participant { until = end }
        case .participantLeave: kind = "leave"
        case .participantJoin: kind = "join"
        case let .participantInvite(p): kind = "invite"; member = EventPeer(p.peer)
        case let .updateSlowmode(_, v): kind = "slowMode"; seconds = v
        case .startGroupCall: kind = "startCall"
        case .endGroupCall: kind = "endCall"
        case let .updateGroupCallSettings(v): kind = "muteNew"; enabled = v
        case let .deleteExportedInvitation(i): kind = "deleteInvite"; value = i.link
        case let .editExportedInvitation(_, i): kind = "editInvite"; value = i.link
        case let .revokeExportedInvitation(i): kind = "revokeInvite"; value = i.link
        case let .participantJoinedViaInvite(i, v): kind = "joinInvite"; value = i.link; enabled = v
        case let .changeHistoryTTL(_, v): kind = "historyTTL"; seconds = v
        case .changeAvailableReactions(_, .all): kind = "allReactions"
        case .changeAvailableReactions(_, .empty): kind = "noReactions"
        case let .changeAvailableReactions(_, .limited(a)): kind = "reactions"; reactions = a.map { switch $0 { case let .builtin(emoji): ["text": emoji] case let .custom(id): ["text": "🤡", "emoji": String(id)] case .stars: ["text": "⭐️"] } }
        case let .createTopic(info): kind = "topicCreated"; value = info.title
        case let .editTopic(p, n): kind = "topicEdited"; old = p.info.title; value = n.info.title; prevIcon = p.info.icon; icon = n.info.icon
            prevClosed = p.isClosed; closed = n.isClosed; prevHidden = p.isHidden; hidden = n.isHidden
        case let .deleteTopic(info): kind = "topicDeleted"; value = info.title
        case let .pinTopic(p, n): kind = "topicPinned"; old = p?.title; value = n?.title
        case let .toggleAntiSpam(v): kind = "antiSpam"; enabled = v
        case let .toggleCopyProtection(v): kind = "copyProtection"; enabled = v
        case let .changeNameColor(p, pi, n, ni): kind = "nameColor"; prevColor = p.rawValue; color = n.rawValue; prevIcon = pi; icon = ni
        case .changeWallpaper: kind = "wallpaper"
        case let .toggleForum(v): kind = "forum"; enabled = v
        case let .togglePreHistoryHidden(v): kind = "hiddenHistory"; enabled = v
        case let .linkedPeerUpdated(p, n): kind = "linkedPeer"; previous = peer(p); updated = peer(n)
        case let .participantToggleAdmin(p, n), let .participantToggleBan(p, n):
            let ban = if case .participantToggleBan = event.action { true } else { false }
            kind = ban ? "restriction" : "promotion"
            member = EventPeer(n.peer)
            prevId = String(p.participant.peerId.toInt64())
            (prevRank, rank) = (p.participant.rank, n.participant.rank)
            let rights: (ChannelParticipant) -> (creator: Bool?, flags: Int32?, until: Int32?) = { switch $0 {
            case let .member(_, _, a, b, _, _): (false, ban ? b?.rights.flags.rawValue : a?.rights.rights.rawValue, b?.rights.untilDate)
            case let .creator(_, a, _): (true, a?.rights.rights.rawValue, nil)
            } }
            (prevCreator, prevFlags, _) = rights(p.participant)
            (creator, flags, until) = rights(n.participant)
        case let .updateDefaultBannedRights(p, n): kind = "defaults"; prevFlags = p.flags.rawValue; flags = n.flags.rawValue
        case let .groupCallUpdateParticipantMuteStatus(target, v): kind = "callMuted"; enabled = v; member = peer(event.peers[target])
        case let .groupCallUpdateParticipantVolume(target, v): kind = "callVolume"; volume = v; member = peer(event.peers[target])
        case let .participantJoinByRequest(i, target): kind = "approved"; value = i.link; member = peer(event.peers[target])
        case let .editRank(target, p, n): kind = "rank"; member = peer(event.peers[target]); prevRank = p; rank = n
        case let .updatePinned(m): kind = "pinned"; hasMessage = m != nil
        case let .deleteMessage(m): kind = "deleted"; author = peer(m.author); hasMessage = true
        case let .editMessage(_, m), let .sendMessage(m): author = peer(m.author); hasMessage = true
            let content: EngineMedia?
            if case let .editMessage(prev, _) = event.action {
                kind = "edit"; content = anyMedia(m); hadMedia = !prev.media.isEmpty
                switch content { case .image?, .file?: media = true; default: media = false }
                equalMedia = prev.media.first.map { m.media.first?.isSemanticallyEqual(to: $0) == true }
            } else {
                kind = "post"
                if let invoice = m.media.first as? TelegramMediaInvoice, case let .full(media) = invoice.extendedMedia { content = EngineMedia(media) } else { content = m.media.first.map(EngineMedia.init) }
            }
            if case let .groupPhoneCall(_, _, _, duration)? = (content?._asMedia() as? TelegramMediaAction)?.action { (groupCall, seconds) = (true, duration) }
        default: kind = "unknown"
        }
    }
}
