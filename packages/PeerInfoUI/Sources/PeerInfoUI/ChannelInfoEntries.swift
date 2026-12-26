import ChatCore
import Foundation
import Postbox
import TelegramCore
import HostedRows
import LoomUI
import SwiftSignalKit
import InAppSettings
import FeatureNavigation
import HiddenChats
import InputDataUI
import LoomCore
import TelegramContext
import TelegramTheme
import TelegramUtils
import AppAnalytics

class ChannelInfoArguments<Context: AccountContextProtocol>: PeerInfoManagedArguments<Context> {
    override var isBroadcastInfo: Bool { true }

    func giftPremium() {
        _ = LoomScreens.present("stars.gifting", context: context, native: ["peerId": peerId, "birthday": false, "profile": getStarGiftsContext?() as Any], window: context.window)
    }

    func visibilitySetup() {
        manageStep?(.changeType)
        guard let page = LoomScreens.controller("channel.visibility", context: context, state: ["peerId": .string(String(peerId.toInt64())), "isChannel": true]) as? LoomScreenController else { return }
        page.onResult = { [weak page] _ in page?.navigationController?.back() }
        pushViewController(page)
    }

    func openPostSuggestions() { pushLoomScreen("channel.suggestpost", state: ["peerId": .int(Int(peerId.toInt64()))]) }

    func toggleAutoTranslate(value: Bool) { _ = context.engine.peers.toggleAutoTranslation(peerId: peerId, enabled: value).start() }

    func openBoostInfo() { showBoostModal(infoOnly: true, autotranslationLevel: context.appConfiguration.channelAutotranslationLevel) }

    func openReactions(allowedReactions: PeerAllowedReactions?, availableReactions: AvailableReactions?, reactionsCount: Int32?, starsAllowed: Bool?) {
        manageStep?(.openReactions)
        guard let availableReactions else { return }
        LoomScreens.open("channel.reactions", context: context, native: ["peerId": peerId, "allowed": allowedReactions as Any, "availableReactions": availableReactions, "maximum": reactionsCount as Any, "paid": starsAllowed as Any], presentation: .modal)
    }

    func stats(_ datacenterId: Int32, monetization: Bool, stars: Bool) {
        let origin = captureAnalyticsContext()
        let lifetime = origin.beginPresentation()
        defer { lifetime.end() }
        if datacenterId == 0 {
            guard let controller = LoomScreens.controller("channel.booststats", context: context, native: ["peerId": peerId]) as? LoomScreenHost else { return }
            if let current = controller.analyticsContext, current.isExcluded || current.scope?.isValid != true {
                controller.analyticsContext = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: current)
            } else {
                controller.analyticsContext = origin
            }
            pushViewController(controller)
        } else {
            pushLoomScreen("stats.sections", native: [
                "peerId": peerId, "isChannel": true, "monetization": monetization, "stars": stars && !monetization, "analyticsContext": origin,
            ])
        }
    }

    func share() {
        let context = self.context
        let peerData = context.engine.data.get(
            TelegramEngine.EngineData.Item.Peer.MainPeer(id: peerId),
            TelegramEngine.EngineData.Item.Peer.ExportedInvitation(id: peerId)
        ) |> deliverOnMainQueue
        _ = peerData.start(next: { peer, invitation in
            guard let peer = peer?._asPeer() else { return }
            var exportedLink: String?
            if case let .link(link, _, _, _, _, _, _, _, _, _, _, _, _)? = invitation { exportedLink = link }
            let link = PeerInfoRowPolicy.shareLink(prefix: context.meUrlPrefix, address: peer.addressName,
                                                   peer: "\(peer.id.id)", invitation: exportedLink)
            LoomScreens.present("share.modal", context: context, state: ["link": .string(link)])
        })
    }

    func report() {
        guard let peer else { return }
        AppActions.perform(.featureReportContent, context, (.peer(peerId), L.report.complicatedPeerTitle(peer.displayTitle)))
    }

    func join_channel() {
        let context = self.context, peerId = self.peerId
        if HiddenChatsContext.context(for: context.account).current.opensWithoutHistory(peerId) {
            _ = HiddenChatsContext.context(for: context.account).releaseFromMain(peerId).start()
            _ = (context.account.postbox.transaction { $0.getPeer(peerId) } |> deliverOnMainQueue).start(next: { [weak self] peer in
                if let channel = peer as? TelegramChannel, channel.participationStatus != .member {
                    ChatCore.joinChannel(context: context, peerId: peerId)
                }
                self?.open_chat(peerId)
            })
            return
        }
        ChatCore.joinChannel(context: context, peerId: peerId)
        open_chat(peerId)
    }

    func open_channel() { open_chat(peerId) }

    func viewChannel() {
        if let modal = pullNavigation()?.modal {
            modal.close()
            let root = context.bindings.rootNavigation()
            if !PeerInfoUIHooks.shared.isChatControllerForPeer(root.controller, peerId, true), let chat = LoomScreens.controller("chat.screen", context: context, state: ["peerId": .int(Int(peerId.toInt64()))]) as? LoomScreenController { LoomScreens.open(chat, in: root) }
        } else { open_chat(peerId) }
    }

    func open_chat(_ peerId: PeerId) {
        if let chat = LoomScreens.controller("chat.screen", context: context, state: ["peerId": .int(Int(peerId.toInt64()))]) as? LoomScreenController { pushViewController(chat) }
    }

    deinit {
        updatePhotoDisposable.dispose()
        visibilitySetupDisposable.dispose()
    }
}

struct ChannelInfoEntry<Context: AccountContextProtocol>: PeerInfoPlannedRow {
    enum Content: Equatable {
        case info(editable: Bool, updatingPhotoState: PeerInfoUpdatingPhotoState?, stories: PeerExpiringStoryListContext.State?, mutedByDefault: Bool, peerView: PeerInfoEntryHeader)
        case scam(title: String, text: String)
        case community(PeerId), manageCommunity(PeerId?)
        case signing(TelegramChannelBroadcastFlags, TelegramChannelBroadcastFlags)
        case about(text: String)
        case userName(value: [UserInfoAddress])
        case peerId(value: String)
        case input
        case admins(count: Int32?)
        case recent
        case blocked(count: Int32?)
        case members(count: Int32?)
        case link, inviteLinks, requests, affiliate
        case reactions(text: String, allowedReactions: PeerAllowedReactions?, availableReactions: AvailableReactions?, reactionsCount: Int32?, starsAllowed: Bool?)
        case welcomeMessages, postSuggestion
        case color(peer: PeerEquatable)
        case autotranslate(peer: PeerEquatable, enabled: Bool)
        case stats(datacenterId: Int32, monetization: Bool, stars: Bool)
        case balance(ton: String?, stars: String?, canSeeTon: Bool, canSeeStars: Bool)
        case discussion(group: PeerEquatable?, participantsCount: Int32?)
        case discussionDesc, aboutDesc
        case verifiedInfo(value: PeerVerification?)
        case leave, report, viewChannel, joinChannel
        case media(PeerInfoEntryMedia)
        case section
    }

    let placement: PeerInfoPlacement
    let content: Content

    func item<C: AccountContextProtocol>(initialSize: NSSize, arguments: PeerInfoArguments<C>) -> HostedRowItem {
        let arguments = arguments as! ChannelInfoArguments<Context>
        let sid = stableId.hashValue
        let actionCardTheme: PeerInfoRowTheme? = (arguments.state as! PeerInfoManagedState).editingState == nil ? .init(cardLayout: PeerInfoCardAppearance.cardLayout) : nil
        switch content {
        case let .info(editable, updatingPhotoState, stories, mutedByDefault, peerView):
            return PeerInfoProfileHeader(initialSize, stableId: sid, context: arguments.context, arguments: arguments, peerView: peerView.view, threadData: nil, threadId: nil, stories: stories, viewType: viewType, editing: editable, updatingPhotoState: updatingPhotoState, updatePhoto: arguments.selectAvatar, giftsContext: arguments.getStarGiftsContext?(), mutedByDefault: mutedByDefault)
        case let .scam(title, text):
            return PeerInfoSharedRows.scam(initialSize, stableId: sid, title: title, text: text, viewType: viewType, context: arguments.context)
        case let .manageCommunity(id):
            return editorAction(initialSize, { if let id { arguments.removeFromCommunity(id) } else { arguments.addToCommunity() } })
        case let .signing(flags, flag):
            return editorAction(initialSize, { arguments.updateDraft { $0.signatureFlags = flag == .messagesShouldHaveSignatures && flags.contains(flag) ? [] : flags.symmetricDifference(flag) } }, type: .switchable(flags.contains(flag)))
        case let .community(id):
            return CommunityInfoRowItem(initialSize, stableId: sid, context: arguments.context, peerId: arguments.peerId, communityId: id, viewType: viewType, customTheme: actionCardTheme)
        case let .about(text): return PeerInfoSharedRows.about(initialSize, stableId: sid, label: placement.role["title"]?.asString ?? L.peerInfo.info, text: text, viewType: viewType, arguments: arguments)
        case let .verifiedInfo(value):
            return PeerInfoProfileTextRow.verification(initialSize, stableId: sid, value: value, fallback: L.peerInfo.verificationInfoChannel, viewType: viewType)
        case let .userName(value): return PeerInfoProfileTextRow.username(initialSize, stableId: sid, addresses: value, viewType: viewType, arguments: arguments) { _ in arguments.share() }
        case let .peerId(value): return PeerInfoProfileTextRow.peerId(initialSize, stableId: sid, value: value, viewType: viewType, arguments: arguments)
        case .viewChannel: return editorAction(initialSize, arguments.viewChannel)
        case .joinChannel: return editorAction(initialSize, arguments.join_channel)
        case let .members(count):
            if editActionKind == .row { return editorAction(initialSize, arguments.members) }
            if placement.role["contactMode"] != nil {
                let row = editorAction(initialSize, arguments.members)
                row.inviteMember = { arguments.visibilitySetupDisposable.set(selectForumMembers(context: arguments.context, peerId: arguments.peerId)) }
                return row
            }
            return PeerInfoActionRowItem(initialSize, stableId: sid, name: L.peerInfo.subscribers, icon: theme.icons[.peerInfoMembers], type: .nextCount(count), viewType: viewType, action: arguments.members, customTheme: actionCardTheme)
        case let .admins(count):
            if editActionKind == .row || placement.role["contactMode"] != nil { return editorAction(initialSize, arguments.admins) }
            return PeerInfoActionRowItem(initialSize, stableId: sid, name: L.peerInfo.administrators, icon: theme.icons[.peerInfoAdmins], type: .nextCount(count), viewType: viewType, action: arguments.admins, customTheme: actionCardTheme)
        case .recent:
            if editActionKind == .row { return editorAction(initialSize, arguments.eventLog) }
            return PeerInfoActionRowItem(initialSize, stableId: sid, name: L.peerInfo.recentActions, icon: theme.icons[.peerInfoRecentActions], type: .next, viewType: viewType, action: arguments.eventLog, customTheme: actionCardTheme)
        case let .blocked(count):
            if editActionKind == .row { return editorAction(initialSize, arguments.blocked) }
            return PeerInfoActionRowItem(initialSize, stableId: sid, name: L.peerInfo.removedUsers, icon: theme.icons[.profile_removed], type: .nextCount(count), viewType: viewType, action: arguments.blocked, customTheme: actionCardTheme)
        case .affiliate: return editorAction(initialSize, { arguments.pushLoomScreen("affiliate.programs", state: ["peerId": .string(String(arguments.peerId.toInt64()))]) })
        case .link: return editorAction(initialSize, arguments.visibilitySetup)
        case .postSuggestion: return editorAction(initialSize, arguments.openPostSuggestions)
        case .discussion: return editorAction(initialSize, arguments.setupDiscussion)
        case .discussionDesc:
            return PeerInfoEditFooterItem(initialSize, stableId: sid, kind: .discussionFooter, text: editorTitle, viewType: viewType)
        case let .reactions(text, allowedReactions, availableReactions, reactionsCount, starsAllowed):
            return editorAction(initialSize, {
                arguments.openReactions(allowedReactions: allowedReactions, availableReactions: availableReactions, reactionsCount: reactionsCount, starsAllowed: starsAllowed)
            }, type: .nextContext(text))
        case .inviteLinks: return editorAction(initialSize, arguments.openInviteLinks)
        case .requests: return editorAction(initialSize, arguments.openRequests)
        case .welcomeMessages: return editorAction(initialSize, arguments.openWelcomeMessages)
        case .leave: return editorAction(initialSize, arguments.delete)
        case .report: return editorAction(initialSize, arguments.report)
        case let .color(peer):
            return editorAction(initialSize, { arguments.openNameColor(peer: peer.peer) }, type: .colorSwatches(PeerInfoAppActions.peerColors(peer.peer, context: arguments.context)))
        case let .autotranslate(peer, enabled):
            let level = (peer.peer as? TelegramChannel)?.approximateBoostLevel ?? 0
            let targetLevel = arguments.context.appConfiguration.channelAutotranslationLevel
            return PeerInfoActionRowItem(initialSize, stableId: sid, name: editorTitle, type: .switchable(enabled), viewType: viewType, action: { if placement.role["draft"] == .bool(true) { arguments.updateDraft { $0.autoTranslate = !enabled } } else { arguments.toggleAutoTranslate(value: !enabled) } }, enabled: level >= targetLevel, disabledAction: arguments.openBoostInfo, boostLevelBadge: level >= targetLevel ? nil : Int(targetLevel))
        case let .stats(datacenterId, monetization, stars):
            return PeerInfoActionRowItem(initialSize, stableId: sid, name: L.peerInfo.statAndBoosts, icon: theme.icons[.profile_channel_stats], type: .next, viewType: viewType, action: { arguments.stats(datacenterId, monetization: monetization, stars: stars) }, customTheme: actionCardTheme)
        case let .balance(ton, stars, canSeeTon, canSeeStars):
            return PeerInfoSharedRows.balance(initialSize, stableId: sid, ton: ton, stars: stars, canSeeTon: canSeeTon, canSeeStars: canSeeStars, viewType: viewType, arguments: arguments, customTheme: actionCardTheme)
        case .input:
            return PeerInfoLoomEditEntry.fieldItem(initialSize, stableId: sid, field: editField, arguments: arguments)
        case .aboutDesc:
            return PeerInfoEditFooterItem(initialSize, stableId: sid, kind: .aboutFooter, text: editorTitle, viewType: viewType)
        case let .media(media):
            return PeerInfoSharedRows.media(initialSize, stableId: sid, media: media, viewType: viewType, arguments: arguments)
        case .section:
            return PeerInfoRowItem(initialSize, height: PeerInfoView<Context>.profileSectionSpacing, stableId: sid, viewType: .separator)
        }
    }
}

func channelInfoEntries<Context: AccountContextProtocol>(
    view: PeerView, arguments: PeerInfoArguments<Context>, mediaTabsData: PeerMediaTabsData, inviteLinksCount: Int32,
    joinRequestsCount: Int32, availableReactions: AvailableReactions?, stories: PeerExpiringStoryListContext.State?,
    revenueState: StarsRevenueStatsContextState?, tonRevenueState: StarsRevenueStatsContextState?, mutedByDefault: Bool,
    resolveMainPeer: (PeerView, any AccountContextProtocol) -> Peer? = { peerInfoMainPeer($0, context: $1) }
) -> [PeerInfoEntry] {
    typealias Entry = ChannelInfoEntry<Context>
    let arguments = arguments as! ChannelInfoArguments<Context>
    let state = arguments.state as! PeerInfoManagedState
    let draft = state.editingState
    let channel = resolveMainPeer(view, arguments.context) as? TelegramChannel
    let flags: TelegramChannelBroadcastFlags, directMessages: Bool
    if case let .broadcast(info)? = channel?.info {
        (flags, directMessages) = (draft?.signatureFlags ?? info.flags, channel?.linkedMonoforumId != nil && info.flags.contains(.hasMonoforum))
    } else { (flags, directMessages) = ([], false) }
    let cached = view.cachedData as? CachedChannelData
    let creator = channel?.flags.contains(.isCreator) == true
    let canSeeTon = cached?.flags.contains(.canViewRevenue) == true
    let canSeeStars = cached?.flags.contains(.canViewStarsRevenue) == true
    let stars = revenueState?.stats?.balances.availableBalance
    let ton = tonRevenueState?.stats?.balances.availableBalance
    let usernames = channel.map(peerInfoProfileUsernames) ?? []
    let controller = arguments.mediaController()
    let discussion = cached?.linkedDiscussionPeerId.peerId.flatMap { view.peers[$0] }
    let address = channel?.usernames.first(where: \.isActive)?.username ?? channel?.username
    let plan = PeerInfoStructure.record("channelProfile", [
        "connectAllowed": .bool(arguments.context.appConfiguration.getBoolValue("starref_connect_allowed", orElse: false)),
        "broadcast": .bool(channel?.isChannel == true), "canPost": .bool(channel?.groupAccess.canPostMessages == true),
        "signing": .bool(flags.contains(.messagesShouldHaveSignatures)), "blockedCount": .int(Int(cached?.participantsSummary.kickedCount ?? 0)),
        "left": .bool(channel?.participationStatus == .left), "participants": .bool(cached?.flags.contains(.canDisplayParticipants) == true),
        "memberCount": cached?.participantsSummary.memberCount.map { .int(Int($0)) } ?? .null, "adminCount": cached?.participantsSummary.adminCount.map { .int(Int($0)) } ?? .null,
        "addMembers": .bool(channel?.groupAccess.canAddMembers == true), "sidebar": .bool(arguments.sidebar), "member": .bool(channel?.participationStatus == .member), "canReport": .bool(channel?.groupAccess.canReport == true),
        "fieldLayout": .int(LoomSkinHost.token("profileFieldLayout", screen: "peerinfo.root") ?? 0),
        "community": .bool(channel?.linkedCommunityId != nil), "address": address.map(Value.string) ?? .null, "linkedMonoforum": .bool(directMessages),
        "welcomeText": draft?.welcomeText.map(Value.string) ?? .null, "hasWelcome": .bool(cached?.flags.contains(.hasWelcomeMessages) == true),
        "linkedAddress": discussion?.addressName.map(Value.string) ?? .null, "linkedTitle": discussion.map { .string($0.displayTitle) } ?? .null,
        "inviteCount": .int(Int(inviteLinksCount)), "level": .int(Int(channel?.approximateBoostLevel ?? 0)),
        "editName": draft?.editingName.map(Value.string) ?? .null, "editDescription": draft.map { .string($0.editingDescriptionText) } ?? .null,
        "missing": .bool(channel == nil), "editing": .bool(draft != nil),
        "creator": .bool(creator), "admin": .bool(channel?.adminRights != nil),
        "changeInfo": .bool(channel?.hasPermission(.changeInfo) == true),
        "adminCanChangeInfo": .bool(channel?.adminRights?.rights.contains(.canChangeInfo) == true),
        "invite": .bool(channel?.canInviteUsers == true), "requests": .int(Int(joinRequestsCount)),
        "welcome": .bool(channel?.hasPermission(.manageWelcomeMessages) == true),
        "scam": .bool(channel?.isScam == true), "fake": .bool(channel?.isFake == true),
        "about": cached?.about.map(Value.string) ?? .null, "usernames": .bool(!usernames.isEmpty),
        "showId": .bool(FastSettings.canViewPeerId), "verified": .bool(channel != nil && (channel?.isVerified == true || cached?.verification != nil)),
        "stats": .bool(cached?.flags.contains(.canViewStats) == true),
        "tonAllowed": .bool(canSeeTon), "starsAllowed": .bool(canSeeStars), "hasRevenue": .bool(stars != nil || ton != nil),
        "loaded": .bool(mediaTabsData.loaded && controller != nil), "collections": .int(mediaTabsData.collections.count)
    ], environment: PeerInfoPresentationLocalization.shared)
    return Entry.entries(plan) { key in
        switch key {
        case "gap": return .section
        case "media": return controller.map { .media(.init(controller: $0, isVisible: plan["media"] == .bool(true), tabs: mediaTabsData)) }
        case "header": return .info(editable: draft != nil, updatingPhotoState: state.updatingPhotoState, stories: stories, mutedByDefault: mutedByDefault, peerView: .init(view: view))
        case "aboutFooter": return .aboutDesc
        case "discussionFooter": return .discussionDesc
        case "leave", "leaveChannel": return .leave
        case "reportChannel": return .report
        case "viewChannel": return .viewChannel
        case "joinChannel": return .joinChannel
        case "verifiedInfo": return .verifiedInfo(value: cached?.verification)
        default: break
        }
        guard let channel else { return nil }
        switch key {
        case "community": return channel.linkedCommunityId.map { .community($0) }
        case "title", "description": return .input
        case "affiliate": return .affiliate
        case "link": return .link
        case "inviteLinks": return .inviteLinks
        case "requests": return .requests
        case "color": return .color(peer: PeerEquatable(peer: channel))
        case "postSuggestion": return .postSuggestion
        case "signatures": return .signing(flags, .messagesShouldHaveSignatures)
        case "signatureProfiles": return .signing(flags, .messagesShouldHaveProfiles)
        case "addToCommunity", "removeFromCommunity": return .manageCommunity(channel.linkedCommunityId)
        case "autotranslate": return .autotranslate(peer: PeerEquatable(peer: channel), enabled: draft?.autoTranslate ?? channel.flags.contains(.autoTranslateEnabled))
        case "reactions":
            let settings = cached?.reactionSettings.knownValue
            let allowed = settings?.allowedReactions
            let text = peerInfoReactionTitle(allowed, availableReactions: availableReactions, showsAllWhenEverythingEnabled: true)
            return .reactions(text: text, allowedReactions: allowed, availableReactions: availableReactions,
                              reactionsCount: settings?.maxReactionCount, starsAllowed: settings?.starsAllowed)
        case "discussion":
            return .discussion(group: PeerEquatable(discussion), participantsCount: nil)
        case "welcomeMessages": return .welcomeMessages
        case "scam": return .scam(title: L.peerInfo.scam, text: L.channelInfo.scamWarning)
        case "fake": return .scam(title: L.peerInfo.fake, text: L.channelInfo.fakeWarning)
        case "about": return cached?.about.map { .about(text: $0) }
        case "usernames": return .userName(value: usernames)
        case "peerId": return .peerId(value: "\(channel.id.id._internalGetInt64Value())")
        case "administrators": return .admins(count: cached?.participantsSummary.adminCount)
        case "members": return .members(count: cached?.participantsSummary.memberCount)
        case "stats": return cached.map { .stats(datacenterId: $0.statsDatacenterId, monetization: canSeeTon, stars: canSeeStars) }
        case "balance": return .balance(ton: ton?.fullyFormatted, stars: stars?.fullyFormatted, canSeeTon: canSeeTon, canSeeStars: canSeeStars)
        case "blocked": return .blocked(count: cached?.participantsSummary.kickedCount)
        case "recentActions": return .recent
        default:
            assertionFailure("Unknown channel profile row \(key)")
            return nil
        }
    }
}
