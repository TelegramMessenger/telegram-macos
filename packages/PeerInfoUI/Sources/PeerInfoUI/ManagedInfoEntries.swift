import HostedRows
import LoomCore
import LoomUI
import TelegramContext
import TelegramCore
import TelegramUtils

func managedInfoEntries<Context: AccountContextProtocol>(_ plan: LoomRecord, view: EngineRawPeerView, peer: EngineRawPeer?, arguments: PeerInfoManagedArguments<Context>, media: PeerMediaTabsData, availableReactions: AvailableReactions?,
                                                         stories: PeerExpiringStoryListContext.State? = nil, ton: String? = nil, stars: String?, mutedByDefault: Bool) -> [PeerInfoEntry] {
    let state = arguments.state as! PeerInfoManagedState
    let channel = peer as? TelegramChannel
    let cached = view.cachedData as? CachedChannelData
    return PeerInfoEntry.Content.entries(plan, arguments) { key, role in
        switch key {
        case "media": return .media(arguments, media, visible: plan["media"] == .bool(true))
        case "header":
            return .header(arguments, .init(view: view, matchesSingleMissingPeer: !arguments.isBroadcastInfo), editing: state.editingState != nil, photo: state.updatingPhotoState,
                           stories: stories, mutedByDefault: mutedByDefault, updatePhoto: arguments.selectAvatar)
        case "about": return .about(arguments, role["text"]?.asString ?? "")
        case "verifiedInfo":
            let value = cached?.verification
            return .init([value]) { PeerInfoProfileTextRow.verification($1, stableId: $0.stableId.hashValue, value: value, fallback: role["text"]?.asString ?? "", viewType: $0.viewType) }
        case "usernames":
            guard let peer else { return nil }
            return PeerInfoProfileTextRow.username(peerInfoProfileUsernames(peer), arguments: arguments, share: arguments.shareAddress)
        case "peerId": return peer.map { .peerId(arguments, "\($0.id.id._internalGetInt64Value())") }
        case "balance":
            let parts = PeerInfoBalancePart.managed(ton: ton, stars: stars)
            return .action(arguments, [parts], balance: parts)
        case "color":
            return channel.map { peer in
                .action(arguments, [PeerEquatable(peer: peer)], role: { $0.merging(["swatches": PeerInfoAppActions.peerColors(peer, context: arguments.context)] as LoomRecord) }, run: { arguments.openNameColor(peer: peer) })
            }
        case "signatures", "signatureProfiles":
            guard case let .broadcast(info)? = channel?.info else { return nil }
            let flags = state.editingState?.signatureFlags ?? info.flags
            let flag: TelegramChannelBroadcastFlags = key == "signatures" ? .messagesShouldHaveSignatures : .messagesShouldHaveProfiles
            return .action(arguments, [flags], role: { $0.merging(["on": .bool(flags.contains(flag))] as LoomRecord) }, run: {
                let next = flag == .messagesShouldHaveSignatures && flags.contains(flag) ? flags.subtracting([flag, .messagesShouldHaveProfiles]) : flags.symmetricDifference(flag)
                arguments.updateDraft { $0.signatureFlags = next == info.flags ? nil : next }
            })
        case "reactions":
            let settings = (view.cachedData as? CachedGroupData)?.reactionSettings.knownValue ?? cached?.reactionSettings.knownValue
            return .action(arguments, [settings?.allowedReactions, availableReactions, settings?.maxReactionCount, settings?.starsAllowed], run: {
                arguments.openReactions(settings?.allowedReactions, available: availableReactions, maximum: settings?.maxReactionCount, paid: settings?.starsAllowed)
            })
        case "community":
            return channel?.linkedCommunityId.map { id in
                .init([id]) { CommunityInfoRowItem($1, stableId: $0.stableId.hashValue, context: arguments.context, peerId: arguments.peerId, communityId: id, viewType: $0.viewType) }
            }
        case "removeFromCommunity": return channel?.linkedCommunityId.map { id in .action(arguments, [id], run: { arguments.removeFromCommunity(id) }) }
        default:
            return .action(arguments, inviteMember: key != "members" || role["contactMode"] == nil ? nil : {
                arguments.visibilitySetupDisposable.set(selectForumMembers(context: arguments.context, peerId: arguments.peerId))
            })
        }
    }
}
