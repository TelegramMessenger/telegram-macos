import HostedRows
import LoomCore
import LoomUI
import Postbox
import TelegramContext
import TelegramCore
import TelegramUtils

struct ManagedInfoEntry<Context: AccountContextProtocol>: PeerInfoPlannedRow {
    enum Content: Equatable {
        case info(editable: Bool, updatingPhotoState: PeerInfoUpdatingPhotoState?, stories: PeerExpiringStoryListContext.State?, mutedByDefault: Bool, peerView: PeerInfoEntryHeader)
        case input, action, footer, warning, about, section
        case addresses([UserInfoAddress])
        case verifiedInfo(PeerVerification?)
        case peerId(String)
        case balance([PeerInfoBalancePart])
        case reactions(PeerAllowedReactions?, available: AvailableReactions?, maximum: Int32?, paid: Bool?)
        case signing(TelegramChannelBroadcastFlags, TelegramChannelBroadcastFlags)
        case color(PeerEquatable)
        case community(PeerId), removeFromCommunity(PeerId)
        case media(PeerInfoEntryMedia)
    }

    let placement: PeerInfoPlacement
    let content: Content

    func item<C: AccountContextProtocol>(initialSize: NSSize, arguments: PeerInfoArguments<C>) -> HostedRowItem {
        let arguments = arguments as! PeerInfoManagedArguments<Context>
        let sid = stableId.hashValue
        switch content {
        case let .info(editable, updatingPhotoState, stories, mutedByDefault, peerView):
            return PeerInfoProfileHeader(initialSize, stableId: sid, context: arguments.context, arguments: arguments, peerView: peerView.view, threadData: nil, threadId: nil, stories: stories, viewType: viewType, editing: editable, updatingPhotoState: updatingPhotoState, updatePhoto: arguments.selectAvatar, giftsContext: arguments.getStarGiftsContext?(), mutedByDefault: mutedByDefault)
        case .input: return PeerInfoLoomEditEntry.fieldItem(initialSize, stableId: sid, field: editField, arguments: arguments)
        case .action:
            let row = actionItem(initialSize, arguments)
            if placement.key == "members", placement.role["contactMode"] != nil {
                row.inviteMember = { arguments.visibilitySetupDisposable.set(selectForumMembers(context: arguments.context, peerId: arguments.peerId)) }
            }
            return row
        case .footer: return footerItem(initialSize)
        case .warning: return warningItem(initialSize, arguments)
        case .about: return aboutItem(initialSize, arguments, text: placement.role["text"]?.asString ?? "")
        case let .addresses(value):
            return PeerInfoProfileTextRow.username(initialSize, stableId: sid, addresses: value, viewType: viewType, arguments: arguments, share: arguments.shareAddress)
        case let .verifiedInfo(value):
            return PeerInfoProfileTextRow.verification(initialSize, stableId: sid, value: value, fallback: placement.role["text"]?.asString ?? "", viewType: viewType)
        case let .peerId(value): return PeerInfoProfileTextRow.peerId(initialSize, stableId: sid, value: value, viewType: viewType, arguments: arguments)
        case let .balance(parts): return actionItem(initialSize, arguments, balance: parts)
        case let .reactions(allowed, available, maximum, paid):
            return actionItem(initialSize, arguments, action: { arguments.openReactions(allowed, available: available, maximum: maximum, paid: paid) })
        case let .signing(flags, flag):
            return actionItem(initialSize, arguments, role: placement.role.merging(["on": .bool(flags.contains(flag))] as LoomRecord), action: { arguments.updateDraft { $0.signatureFlags = flag == .messagesShouldHaveSignatures && flags.contains(flag) ? [] : flags.symmetricDifference(flag) } })
        case let .color(peer):
            return actionItem(initialSize, arguments, role: placement.role.merging(["swatches": PeerInfoAppActions.peerColors(peer.peer, context: arguments.context)] as LoomRecord), action: { arguments.openNameColor(peer: peer.peer) })
        case let .community(id):
            let editing = (arguments.state as! PeerInfoManagedState).editingState != nil
            return CommunityInfoRowItem(initialSize, stableId: sid, context: arguments.context, peerId: arguments.peerId, communityId: id, viewType: viewType, customTheme: editing ? nil : .init(cardLayout: PeerInfoCardAppearance.cardLayout))
        case let .removeFromCommunity(id): return actionItem(initialSize, arguments, action: { arguments.removeFromCommunity(id) })
        case let .media(media): return mediaItem(initialSize, arguments, media)
        case .section:
            return PeerInfoRowItem(initialSize, height: PeerInfoView<Context>.profileSectionSpacing, stableId: sid, viewType: .separator)
        }
    }
}

extension ManagedInfoEntry {
    static func rows(_ plan: LoomRecord, view: PeerView, peer: Peer?, arguments: PeerInfoManagedArguments<Context>, media: PeerMediaTabsData, availableReactions: AvailableReactions?,
                     stories: PeerExpiringStoryListContext.State? = nil, ton: String? = nil, stars: String?, mutedByDefault: Bool) -> [PeerInfoEntry] {
        let state = arguments.state as! PeerInfoManagedState
        let channel = peer as? TelegramChannel
        let cached = view.cachedData as? CachedChannelData
        return entries(plan) { key, _ in
            switch key {
            case "gap": return .section
            case "media": return arguments.mediaController().map { .media(.init(controller: $0, isVisible: plan["media"] == .bool(true), tabs: media)) }
            case "header": return .info(editable: state.editingState != nil, updatingPhotoState: state.updatingPhotoState, stories: stories, mutedByDefault: mutedByDefault, peerView: .init(view: view, matchesSingleMissingPeer: !arguments.isBroadcastInfo))
            case "title", "description": return .input
            case "aboutFooter", "forumFooter", "discussionFooter": return .footer
            case "scam", "fake": return .warning
            case "about": return .about
            case "verifiedInfo": return .verifiedInfo(cached?.verification)
            case "usernames": return peer.map { .addresses(peerInfoProfileUsernames($0)) }
            case "peerId": return peer.map { .peerId("\($0.id.id._internalGetInt64Value())") }
            case "balance": return .balance(PeerInfoBalancePart.managed(ton: ton, stars: stars))
            case "color": return channel.map { .color(PeerEquatable(peer: $0)) }
            case "signatures", "signatureProfiles":
                guard case let .broadcast(info)? = channel?.info else { return nil }
                return .signing(state.editingState?.signatureFlags ?? info.flags, key == "signatures" ? .messagesShouldHaveSignatures : .messagesShouldHaveProfiles)
            case "reactions":
                let settings = (view.cachedData as? CachedGroupData)?.reactionSettings.knownValue ?? cached?.reactionSettings.knownValue
                return .reactions(settings?.allowedReactions, available: availableReactions, maximum: settings?.maxReactionCount, paid: settings?.starsAllowed)
            case "community": return channel?.linkedCommunityId.map { .community($0) }
            case "removeFromCommunity": return channel?.linkedCommunityId.map { .removeFromCommunity($0) }
            default: return .action
            }
        }
    }
}
