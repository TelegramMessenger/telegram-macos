import Postbox
import TelegramCore

package struct EventPeer: Encodable {
    struct User: Encodable {
        let firstName: String?, lastName: String?, phone: String?, anonymous: Bool
    }
    let id: String, rawId: Int64, title: String?, username: String?, user: User?, group: Bool, creator: Bool

    package init(_ peer: Peer, creator: Bool = false) {
        id = String(peer.id.toInt64())
        rawId = peer.id.id._internalGetInt64Value()
        username = peer.addressName
        self.creator = creator
        group = peer is TelegramGroup || (peer as? TelegramChannel).map { channel in
            if case .group = channel.info { true } else { channel.flags.contains(.isGigagroup) }
        } ?? false
        user = (peer as? TelegramUser).map { User(firstName: $0.firstName, lastName: $0.lastName, phone: $0.phone, anonymous: $0.id.isAnonymousSavedMessages) }
        title = (peer as? TelegramChannel)?.title ?? (peer as? TelegramGroup)?.title ?? (peer as? TelegramCommunity)?.title
    }
}

package struct EventAdmins: Encodable {
    let ready = true
    let channel: Bool, admins: [EventPeer]

    package init(channel: Bool, admins: [EventPeer]) {
        self.channel = channel
        self.admins = admins
    }
}

package struct AdminLogPage: Encodable {
    let events: [AdminLogFact], more: Bool, complete: Bool

    package init(events: [AdminLogFact], more: Bool, complete: Bool) {
        self.events = events
        self.more = more
        self.complete = complete
    }
}

package struct AdminLogFact: Encodable {
    let id: String, date: Int32, actorId: String, actor: EventPeer?, kind: String
    var member: EventPeer?, author: EventPeer?, previous: EventPeer?, updated: EventPeer?
    var prevFlags: Int32?, flags: Int32?, until: Int32?, prevRank: String?, rank: String?
    var prevCreator: Bool?, creator: Bool?, prevId: String?
    var old: String?, value: String?, enabled: Bool?, seconds: Int32?, reactions: [String]?
    var hasMessage: Bool?, media: Bool?, hadMedia: Bool?, equalMedia: Bool?, groupCall: Bool?
    var prevColor: Int32?, color: Int32?, prevIcon: Int64?, icon: Int64?

    package init(_ entry: ChannelAdminEventLogEntry, media anyMedia: (Message) -> Media?) {
        let event = entry.event
        id = String(event.id)
        date = event.date
        actorId = String(event.peerId.toInt64())
        func peer(_ p: Peer?) -> EventPeer? { p.map { EventPeer($0) } }
        actor = peer(entry.peers[event.peerId])
        switch event.action {
        case let .changeTitle(p, n): kind = "title"; old = p; value = n
        case let .changeAbout(p, n): kind = "about"; old = p; value = n
        case let .changeUsername(p, n): kind = "link"; old = p; value = n
        case let .changePhoto(_, n): kind = "photo"; enabled = !n.0.isEmpty
        case let .changeStickerPack(_, n): kind = "stickerPack"; enabled = n != nil
        case let .toggleInvites(v): kind = "invites"; enabled = v
        case let .toggleSignatures(v): kind = "signatures"; enabled = v
        case .participantLeave: kind = "leave"
        case .participantJoin: kind = "join"
        case let .participantInvite(p): kind = "invite"; member = peer(p.peer._asPeer())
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
        case let .changeAvailableReactions(_, .limited(a)): kind = "reactions"; reactions = a.map { if case let .builtin(emoji) = $0 { emoji } else { "" } }
        case let .createTopic(info): kind = "topicCreated"; value = info.title
        case let .editTopic(p, n): kind = "topicEdited"; old = p.info.title; value = n.info.title
        case let .toggleAntiSpam(v): kind = "antiSpam"; enabled = v
        case let .toggleCopyProtection(v): kind = "copyProtection"; enabled = v
        case let .changeNameColor(p, pi, n, ni): kind = "nameColor"; prevColor = p.rawValue; color = n.rawValue; prevIcon = pi; icon = ni
        case .changeWallpaper: kind = "wallpaper"
        case let .toggleForum(v): kind = "forum"; enabled = v
        case let .togglePreHistoryHidden(v): kind = "hiddenHistory"; enabled = v
        case let .linkedPeerUpdated(p, n): kind = "linkedPeer"; previous = peer(p); updated = peer(n)
        case let .participantToggleAdmin(p, n), let .participantToggleBan(p, n):
            let ban: Bool
            if case .participantToggleBan = event.action { ban = true } else { ban = false }
            kind = ban ? "restriction" : "promotion"
            member = peer(n.peer._asPeer())
            prevId = String(p.participant.peerId.toInt64())
            prevRank = p.participant.rank
            rank = n.participant.rank
            switch p.participant {
            case let .member(_, _, a, b, _, _): prevCreator = false; prevFlags = ban ? b?.rights.flags.rawValue : a?.rights.rights.rawValue
            case let .creator(_, a, _): prevCreator = true; prevFlags = a?.rights.rights.rawValue
            }
            switch n.participant {
            case let .member(_, _, a, b, _, _): creator = false; flags = ban ? b?.rights.flags.rawValue : a?.rights.rights.rawValue; until = b?.rights.untilDate
            case let .creator(_, a, _): creator = true; flags = a?.rights.rights.rawValue
            }
        case let .updateDefaultBannedRights(p, n): kind = "defaults"; prevFlags = p.flags.rawValue; flags = n.flags.rawValue
        case let .groupCallUpdateParticipantMuteStatus(target, v): kind = "callMuted"; enabled = v; member = peer(entry.peers[target])
        case let .participantJoinByRequest(i, target): kind = "approved"; value = i.link; member = peer(entry.peers[target])
        case let .editRank(target, p, n): kind = "rank"; member = peer(entry.peers[target]); prevRank = p; rank = n
        case let .updatePinned(m): kind = "pinned"; hasMessage = m != nil
        case let .deleteMessage(m): kind = "deleted"; author = peer(m.author); hasMessage = true
        case let .editMessage(_, m), let .sendMessage(m):
            let content: Media?
            if case let .editMessage(prev, _) = event.action {
                kind = "edit"
                content = anyMedia(m)
                media = content is TelegramMediaImage || content is TelegramMediaFile
                hadMedia = !prev.media.isEmpty
                equalMedia = prev.media.first.map { m.media.first?.isSemanticallyEqual(to: $0) == true }
            } else {
                kind = "post"
                if let invoice = m.media.first as? TelegramMediaInvoice, case let .full(media) = invoice.extendedMedia { content = media } else { content = m.media.first }
            }
            author = peer(m.author)
            hasMessage = true
            if let action = (content as? TelegramMediaAction)?.action, case let .groupPhoneCall(_, _, _, duration) = action {
                groupCall = true
                seconds = duration
            }
        default: kind = "unknown"
        }
    }
}

package func channelEventLogMessageWithTimestamp(_ message: Message, _ timestamp: Int32) -> Message {
    Message(stableId: message.stableId, stableVersion: message.stableVersion, id: message.id, globallyUniqueId: message.globallyUniqueId, groupingKey: message.groupingKey, groupInfo: message.groupInfo, threadId: message.threadId, timestamp: timestamp, flags: message.flags, tags: message.tags, globalTags: message.globalTags, localTags: message.localTags, customTags: [], forwardInfo: message.forwardInfo, author: message.author, text: message.text, attributes: message.attributes, media: message.media, peers: message.peers, associatedMessages: message.associatedMessages, associatedMessageIds: message.associatedMessageIds, associatedMedia: message.associatedMedia, associatedThreadInfo: message.associatedThreadInfo, associatedStories: message.associatedStories)
}
