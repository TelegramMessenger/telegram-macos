import InputDataUI
import LoomCore
import LoomUI
import HostedRows
import LoomAppKit; import FoundationUtils
import Postbox
import TelegramCore
import ObjcUtils
import TelegramContext
import TelegramUtils
import TelegramTheme
import ChatHistoryModel

private let eventLogMessage = FeatureStrings("channel.eventlog.message")

typealias EventLogText = LoomCoreTextBackend.Label.SpanText

private extension LoomCoreTextBackend.Label.SpanText {
    mutating func add(link: Any, for range: NSRange, color: NSColor = presentation.colors.link) {
        update(range) {
            $0.linkValue = link
            $0.color = color
        }
    }

    mutating func addLinks(_ links: [(range: NSRange, value: Any)], color: NSColor) {
        for link in links { add(link: link.value, for: link.range, color: color) }
    }
}

private func getGroupPeers(_ actions: [AdminLogEventAction]) -> [Peer] {
    var seen = Set<PeerId>()
    return actions.compactMap { action -> Peer? in
        guard case let .deleteMessage(message) = action, let author = message.author, seen.insert(author.id).inserted else { return nil }
        return author
    }
}

private let banHelp: [TelegramChatBannedRightsFlags] = [
    .banSendText, .banReadMessages, .banChangeInfo, .banSendPhotos, .banSendVideos, .banSendFiles,
    .banSendMusic, .banSendVoice, .banSendInstantVideos, .banSendStickers, .banSendGifs, .banSendReactions,
    .banAddMembers, .banPinMessages, .banManageTopics, .banSendInline, .banSendPolls, .banEmbedLinks, .banEditRank,
]

private let adminRights: [TelegramChatAdminRightsFlags] = [.canChangeInfo, .canPostMessages, .canManageDirect, .canEditMessages, .canDeleteMessages, .canBanUsers,
                                                          .canInviteUsers, .canPinMessages, .canManageTopics, .canManageCalls, .canAddAdmins, .canBeAnonymous]

func eventLogAdminRightsDiff(added: TelegramChatAdminRightsFlags, removed: TelegramChatAdminRightsFlags) -> [String] {
    adminRights.filter(added.contains).map { "\n+ \($0.localizedString)" } + adminRights.filter(removed.contains).map { "\n- \($0.localizedString)" }
}

func eventLogBannedRightsDiff(added: TelegramChatBannedRightsFlags, removed: TelegramChatBannedRightsFlags) -> [String] {
    banHelp.filter(added.contains).map { "\n- \($0.localizedString)" } + banHelp.filter(removed.contains).map { "\n+ \($0.localizedString)" }
}

private func caption(_ text: EventLogText, lineLimit: Int = 0) -> ChatEventLogText { ChatEventLogText(text, lineLimit: lineLimit, alignment: .left) }

func eventLogServiceRow(size: NSSize, entry: ChannelAdminEventLogEntry, isGroup: Bool, chatInteraction: ChatEventLogInteractionHandle,
                        group: [ChannelAdminEventLogEntry], groupRevealed: Bool, toggleGroup: @escaping () -> Void) -> HostedRowItem {
    let context = chatInteraction.interactionContext
    let peerId = entry.event.peerId, eventDate = entry.event.date, action = entry.event.action, peers = entry.peers
    let accountPeerId = context.peerId, meUrlPrefix = context.meUrlPrefix, groupActions = group.map(\.event.action)
    let peerInfoLink: (PeerId, Bool) -> Any = { chatInteraction.peerInfoLink(peerId: $0, openChat: $1) }
    let mentionLinks = chatInteraction.mentionAndHashtagLinks
    var serviceText = EventLogText()
    var contentMessageItem: ChatEventLogCompactServiceBlock?, imageArguments: TransformImageArguments?
    var image: TelegramMediaImage?

    if let peer = peers[peerId] {
        var contentName = EventLogText()
        let date = EventLogText(DateUtils.string(forMessageListDate: eventDate), font: .normal(.short), color: theme.colors.grayText)
        let nameColor = accountPeerId == peer.id ? theme.colors.link : eventLogPeerNameColor(abs(Int(peer.id.id._internalGetInt64Value()) % 7))
        let range = contentName.append(peer.displayTitle, font: .medium(.text), color: nameColor)
        contentName.add(link: peerInfoLink(peer.id, false), for: range, color: nameColor)
        var changedInfo: (prev: String, new: String, panelText: String?)?
        let markdownValues = LoomMarkdownTemplate()
        var serviceInfo: (text: String, firstLink: (range: String, link: Any), secondLink: (range: String, link: Any)?)?
        let peerLink = (range: peer.displayTitle, link: peerInfoLink(peer.id, false))
        func service(_ kind: String, _ enabled: Bool = false, detail: String = "", extra: String = "", second: (String, Any)? = nil) {
            let text = eventLogMessage(["kind": .string(kind), "actor": .string(actor()), "enabled": .bool(enabled), "group": .bool(isGroup),
                                     "count": .int(groupActions.count), "detail": .string(detail), "extra": .string(extra)])
            setService(text, second: second)
        }
        func actor() -> String { markdownValues.insert(peer.displayTitle) }
        func memberText(_ kind: String, _ member: Peer, rank: String? = nil, changed: Bool = false, banned: Bool = false, rights: TelegramChatBannedRights? = nil) -> String {
            let until = rights.flatMap { $0.untilDate == 0 || $0.untilDate == .max ? nil : $0.formattedUntilDate } ?? ""
            return eventLogMessage(["kind": .string(kind), "name": .string(member.displayTitle), "handle": .string(member.addressName.map { "(@\($0))" } ?? ""),
                                    "rank": rank.map(Value.string) ?? .null, "changed": .bool(changed), "banned": .bool(banned), "restricted": .bool(rights != nil), "until": .string(until)])
        }
        func inviteLink(_ invite: ExportedInvitation) -> String? {
            guard case let .link(link, _, _, _, _, _, _, _, _, _, _, _, _) = invite else { return nil }
            return link.replacingOccurrences(of: "https://", with: "")
        }
        func setService(_ text: String, second: (range: String, link: Any)? = nil) { serviceInfo = (text, peerLink, second) }
        func setContent(_ text: EventLogText, memberPeer: Peer? = nil) {
            var message = text
            message.updateAll { $0.font = .italic(.text) }
            if let memberPeer {
                message.addLinks(mentionLinks(message.string), color: theme.colors.link)
                message.add(link: peerInfoLink(memberPeer.id, false), for: message.range(of: memberPeer.displayTitle))
            }
            contentMessageItem = ChatEventLogCompactServiceBlock(peer: peer, name: caption(contentName, lineLimit: 1), date: caption(date), content: caption(message), panel: nil)
        }
        func appendBanDiff(_ message: inout EventLogText, added: TelegramChatBannedRightsFlags, removed: TelegramChatBannedRightsFlags) {
            for line in eventLogBannedRightsDiff(added: added, removed: removed) { message.append(line, font: .normal(.text), color: theme.colors.text) }
        }
        func setMessageAction(_ message: Message, media: Media?, fallback: String) {
            if let action = (media as? TelegramMediaAction)?.action, case let .groupPhoneCall(_, _, _, duration) = action {
                if let duration { service("callEnd", message.author?.id == accountPeerId, detail: autoremoveLocalized(Int(duration))) }
                return
            }
            service(fallback)
        }
        func setAdminDiff(memberId: PeerId, prevInfo: ChannelParticipantAdminInfo?, newInfo: ChannelParticipantAdminInfo?, prevRank: String?, newRank: String?) {
            guard let memberPeer = peers[memberId] else { return }
            let prevFlags = prevInfo?.rights.rights ?? [], newFlags = newInfo?.rights.rights ?? []
            let added = newFlags.subtracting(prevFlags)
            let removed = prevFlags.subtracting(newFlags)
            var message = EventLogText()
            func line(_ text: String) { message.append(text, font: .normal(.text), color: theme.colors.text) }
            if prevRank != newRank && removed.isEmpty && added.isEmpty { line(memberText("rank", memberPeer, rank: newRank)) } else {
                line(memberText("promotion", memberPeer, changed: prevInfo != nil))
                eventLogAdminRightsDiff(added: added, removed: removed).forEach(line)
                if prevRank != newRank { line("\n" + memberText("rankDiff", memberPeer, rank: newRank)) }
            }
            setContent(message, memberPeer: memberPeer)
        }
        switch action {
        case let .changeStickerPack(_, new): service("stickerPack", new != nil)
        case let .updatePinned(message): service("pinned", message != nil)
        case let .toggleInvites(v): service("invites", v)
        case let .toggleSignatures(v): service("signatures", v)
        case .participantLeave: service("leave")
        case .participantJoin: service("join")
        case let .participantInvite(new):
            let member = new.peer._asPeer()
            service("invited", detail: markdownValues.insert(member.displayTitle), second: (member.displayTitle, peerInfoLink(member.id, false)))
        case let .updateSlowmode(_, v): service("slowMode", detail: v.flatMap { $0 != 0 ? autoremoveLocalized(Int($0)) : nil } ?? "")
        case .startGroupCall: service("startCall")
        case .endGroupCall: service("endCall")
        case let .updateGroupCallSettings(muted): service("muteNew", muted)
        case let .deleteExportedInvitation(i): if let link = inviteLink(i) { service("deleteInvite", detail: markdownValues.insert(link)) }
        case let .editExportedInvitation(_, i): if let link = inviteLink(i) { service("editInvite", detail: markdownValues.insert(link)) }
        case let .revokeExportedInvitation(i): if let link = inviteLink(i) { service("revokeInvite", detail: markdownValues.insert(link)) }
        case let .participantJoinedViaInvite(i, f): if let link = inviteLink(i) { service("joinInvite", f, detail: markdownValues.insert(link)) }
        case let .changeHistoryTTL(_, v): service("historyTTL", detail: v.flatMap { $0 > 0 ? timeIntervalString(Int($0)) : nil } ?? "")
        case .changeAvailableReactions(_, .all): service("allReactions")
        case .changeAvailableReactions(_, .empty): service("noReactions")
        case let .changeAvailableReactions(_, .limited(a)): service("reactions", detail: markdownValues.insert(a.map(\.string.fixed).joined(separator: ", ")))
        case let .createTopic(info): service("topicCreated", detail: markdownValues.insert(info.title))
        case let .editTopic(prev, new) where prev.info.title != new.info.title: service("topicEdited", detail: markdownValues.insert(new.info.title))
        case let .toggleAntiSpam(v): service("antiSpam", v)
        case let .toggleCopyProtection(v): service("copyProtection", v)
        case let .changeNameColor(pc, pi, nc, ni): service("nameColor", pc != nc, detail: pi != ni ? "emoji" : "")
        case .changeWallpaper: service("wallpaper")
        case let .toggleForum(v): service("forum", v)
        case let .togglePreHistoryHidden(v): service("hiddenHistory", v)
        case let .changeTitle(prev, new):
            changedInfo = (prev, new, prev.isEmpty ? nil : eventLogMessage(["kind": "previousTitle"]))
            service("title")
        case let .changeAbout(prev, new):
            changedInfo = (prev, new, prev.isEmpty ? nil : eventLogMessage(["kind": "previousDesc"]))
            service("about", !new.isEmpty)
        case let .changeUsername(prev, new):
            changedInfo = (meUrlPrefix + prev, new.isEmpty ? "" : meUrlPrefix + new, prev.isEmpty ? nil : eventLogMessage(["kind": "previousLink"]))
            service("link", !new.isEmpty)
        case let .linkedPeerUpdated(previous, updated):
            if let updated {
                service("linked", detail: markdownValues.insert(updated.displayTitle), second: (updated.displayTitle, peerInfoLink(updated.id, true)))
            } else if let previous {
                if isGroup { service("unlinked", detail: markdownValues.insert(previous.displayTitle), second: (previous.displayTitle, peerInfoLink(previous.id, true))) }
                else { service("unlinkedGroup") }
            } else { setService("") }
        case let .participantToggleAdmin(prev, new):
            switch (prev.participant, new.participant) {
            case let (.member(memberId, _, prevInfo, _, prevRank, _), .member(_, _, newInfo, _, newRank, _)):
                setAdminDiff(memberId: memberId, prevInfo: prevInfo, newInfo: newInfo, prevRank: prevRank, newRank: newRank)
            case let (.creator(memberId, prevInfo, prevRank), .creator(newId, newInfo, newRank)) where newId == memberId:
                setAdminDiff(memberId: memberId, prevInfo: prevInfo, newInfo: newInfo, prevRank: prevRank, newRank: newRank)
            case let (.member, .creator(memberId, _, _)):
                if let memberPeer = peers[memberId] {
                    setContent(EventLogText(memberText("transfer", memberPeer), font: .normal(.text), color: theme.colors.text), memberPeer: memberPeer)
                }
            default: break
            }
        case .deleteMessage:
            let groupPeers = getGroupPeers(groupActions)
            let names: String = switch groupPeers.count {
            case 0: ""
            case 1: groupPeers[0].compactDisplayTitle
            default: eventLogMessage(["kind": "names", "detail": .string(groupPeers.dropLast().map(\.compactDisplayTitle).joined(separator: ", ")), "extra": .string(groupPeers.last!.compactDisplayTitle)])
            }
            service("deleted", groupRevealed, detail: markdownValues.insert(names))
        case let .editMessage(prev, new):
            if new.anyMedia is TelegramMediaImage || new.anyMedia is TelegramMediaFile {
                setService(eventLogMessage(["kind": "mediaEdit", "actor": .string(actor()), "enabled": .bool(!prev.media.isEmpty), "same": .bool(prev.media.first.map { new.media[0].isSemanticallyEqual(to: $0) } ?? false)]))
            } else {
                setMessageAction(new, media: new.anyMedia, fallback: "edit")
            }
        case let .sendMessage(new):
            let sendMedia: Media? = if let invoice = new.media.first as? TelegramMediaInvoice, case let .full(media) = invoice.extendedMedia { media } else { new.media.first }
            setMessageAction(new, media: sendMedia, fallback: "post")
        case let .participantToggleBan(prev, new):
            if case let .member(memberId, _, _, prevBanInfo, _, _) = prev.participant,
               case let .member(_, _, _, newBanInfo, _, _) = new.participant,
               let memberPeer = peers[memberId] {
                let prevFlags = prevBanInfo?.rights.flags ?? [], newFlags = newBanInfo?.rights.flags ?? []
                let added = newFlags.subtracting(prevFlags), removed = prevFlags.subtracting(newFlags)
                let text = memberText("restriction", memberPeer, changed: prevBanInfo != nil, banned: added.contains(.banReadMessages), rights: newBanInfo?.rights)
                var message = EventLogText(text, font: .normal(.text), color: theme.colors.text)
                if !added.contains(.banReadMessages) { appendBanDiff(&message, added: added, removed: removed) }
                setContent(message, memberPeer: memberPeer)
            }
        case let .changePhoto(_, new):
            if !new.0.isEmpty {
                let size = NSMakeSize(70, 70)
                imageArguments = TransformImageArguments(corners: LoomImageOptions(radius: size.width / 2), imageSize: size, boundingSize: size)
                image = TelegramMediaImage(imageId: MediaId(namespace: 0, id: 0), representations: new.0, immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
            }
            service("photo", !new.0.isEmpty)
        case let .updateDefaultBannedRights(prev, new):
            var message = EventLogText(eventLogMessage(["kind": "defaults"]), font: .normal(.text), color: theme.colors.text)
            appendBanDiff(&message, added: new.flags.subtracting(prev.flags), removed: prev.flags.subtracting(new.flags))
            setContent(message)
        case let .groupCallUpdateParticipantMuteStatus(targetId, isMuted):
            if let secondary = peers[targetId] {
                service("callMuted", isMuted, detail: markdownValues.insert(secondary.displayTitle), second: (secondary.displayTitle, peerInfoLink(secondary.id, true)))
            }
        case let .participantJoinByRequest(invite, targetId):
            if let secondary = peers[targetId], let link = inviteLink(invite) {
                service("approved", detail: markdownValues.insert(link), extra: markdownValues.insert(secondary.displayTitle), second: (secondary.displayTitle, peerInfoLink(secondary.id, true)))
            }
        case let .editRank(targetId, _, newRank):
            if let memberPeer = peers[targetId] {
                setContent(EventLogText(memberText("rank", memberPeer, rank: newRank.isEmpty ? nil : newRank), font: .normal(.text), color: theme.colors.text), memberPeer: memberPeer)
            }
        default: break
        }
        if let serviceInfo {
            serviceText = EventLogText(markdownLinks: serviceInfo.text, body: (.normal(.text), theme.colors.grayText), link: (.medium(.text), theme.colors.link),
                                       alignment: .natural, substitute: markdownValues.substituted, linkValue: { _ in LinkHooks.shared.callbackLink("", { _ in toggleGroup() }) })
            for item in [serviceInfo.firstLink, serviceInfo.secondLink].compactMap({ $0 }) {
                serviceText.update(serviceText.range(of: item.range)) {
                    $0.linkValue = item.link
                    $0.color = presentation.colors.link
                    $0.font = .medium(.text)
                }
            }
        }
        if let changedInfo {
            var newContent = EventLogText(changedInfo.new, font: .normal(.text), color: theme.colors.text)
            var prevContent = EventLogText(changedInfo.prev, font: .normal(12.5), color: theme.colors.text)
            newContent.addLinks(mentionLinks(newContent.string), color: theme.colors.link)
            prevContent.addLinks(mentionLinks(prevContent.string), color: theme.colors.link)
            let panel = changedInfo.panelText.map {
                (header: caption(EventLogText($0, font: .medium(.text), color: theme.colors.accent), lineLimit: 1), content: caption(prevContent))
            }
            contentMessageItem = ChatEventLogCompactServiceBlock(peer: peer, name: caption(contentName, lineLimit: 1), date: caption(date), content: caption(newContent), panel: panel)
        }
    }
    func moderationMenuItems() -> [ContextMenuItem] {
        guard let channel = chatInteraction.peer as? TelegramChannel, !channel.isChannel, channel.hasPermission(.banMembers) else { return [] }
        var participant: ChannelParticipant?
        var targetPeers: [Peer] = []
        switch entry.event.action {
        case .deleteMessage: targetPeers = getGroupPeers(groupActions)
        case let .participantToggleBan(_, new), let .participantToggleAdmin(_, new), let .participantInvite(new):
            targetPeers = [new.peer._asPeer()]; participant = new.participant
        case let .editMessage(_, message), let .sendMessage(message): if let author = message.author { targetPeers = [author] }
        default: if let peer = entry.peers[entry.event.peerId] { targetPeers = [peer] }
        }
        let candidates: [Value] = targetPeers.enumerated().map { index, peer in
            .record(["index": .int(index), "name": .string(peer.compactDisplayTitle), "own": .bool(peer.id == context.peerId),
                     "user": .bool(peer.isUser || peer.isBot)])
        }
        let data: Value = .record(["peers": .list(candidates), "revealed": .bool(groupRevealed), "count": .int(group.count)])
        return LoomMenuHost.items("eventlog.moderation.menu", bundle: .module, data: data, custom: { fields in
            guard let index = fields["index"]?.asInt, targetPeers.indices.contains(index) else { return [] }
            return AppActions.perform(.channelAdminParticipantModerationMenuItems, context, (channel, targetPeers[index], participant)) ?? []
        }) { [toggleGroup] id in if id.text == "more" { toggleGroup() } }
    }

    let input = ChatEventLogCompactServiceInput(
        size: size, stableId: AnyHashable(entry.event.id), interaction: chatInteraction,
        text: ChatEventLogText(serviceText, lineLimit: 0, alignment: .center), block: contentMessageItem,
        image: image, imageArguments: imageArguments, accessibilityLabel: serviceText.string.trimmingCharacters(in: .whitespacesAndNewlines),
        menu: moderationMenuItems
    )
    return (AppActions.perform(.chatMakeCompactEventLogServiceItem, context, input) as? HostedRowItem) ?? HostedRowItem(size)
}

private func eventLogPeerNameColor(_ index: Int) -> NSColor {
    [theme.colors.groupPeerNameRed, theme.colors.groupPeerNameOrange, theme.colors.groupPeerNameViolet, theme.colors.groupPeerNameGreen, theme.colors.groupPeerNameCyan, theme.colors.groupPeerNameLightBlue, theme.colors.groupPeerNameBlue][index]
}
