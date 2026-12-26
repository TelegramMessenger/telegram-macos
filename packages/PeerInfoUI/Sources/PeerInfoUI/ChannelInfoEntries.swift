import ChatCore
import Foundation
import Postbox
import TelegramCore
import LoomUI
import SwiftSignalKit
import InAppSettings
import FeatureNavigation
import HiddenChats
import InputDataUI
import LoomCore
import TelegramContext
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

    override func perform(_ key: String, _ role: LoomRecord) {
        switch key {
        case "link": visibilitySetup()
        case "postSuggestion": openPostSuggestions()
        case "affiliate": pushLoomScreen("affiliate.programs", state: ["peerId": .string(String(peerId.toInt64()))])
        case "reportChannel": report()
        case "viewChannel": viewChannel()
        case "joinChannel": join_channel()
        case "stats": stats(Int32(role["datacenter"]?.asInt ?? 0), monetization: role["ton"] == .bool(true), stars: role["stars"] == .bool(true))
        case "autotranslate":
            let value = role["on"] != .bool(true)
            if role["enabled"] == .bool(false) { openBoostInfo() }
            else if role["draft"] == .bool(true) { updateDraft { $0.autoTranslate = value } }
            else { toggleAutoTranslate(value: value) }
        default: super.perform(key, role)
        }
    }

    override func shareAddress(_ link: String) { share() }

    func toggleAutoTranslate(value: Bool) { _ = context.engine.peers.toggleAutoTranslation(peerId: peerId, enabled: value).start() }

    func openBoostInfo() { showBoostModal(infoOnly: true, autotranslationLevel: context.appConfiguration.channelAutotranslationLevel) }

    override func openReactions(_ allowed: PeerAllowedReactions?, available: AvailableReactions?, maximum: Int32?, paid: Bool?) {
        manageStep?(.openReactions)
        guard let available else { return }
        LoomScreens.open("channel.reactions", context: context, native: ["peerId": peerId, "allowed": allowed as Any, "availableReactions": available, "maximum": maximum as Any, "paid": paid as Any], presentation: .modal)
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

func channelInfoEntries<Context: AccountContextProtocol>(
    view: PeerView, arguments: PeerInfoArguments<Context>, mediaTabsData: PeerMediaTabsData, inviteLinksCount: Int32,
    joinRequestsCount: Int32, availableReactions: AvailableReactions?, stories: PeerExpiringStoryListContext.State?,
    revenueState: StarsRevenueStatsContextState?, tonRevenueState: StarsRevenueStatsContextState?, mutedByDefault: Bool,
    resolveMainPeer: (PeerView, any AccountContextProtocol) -> Peer? = { peerInfoMainPeer($0, context: $1) }
) -> [PeerInfoEntry] {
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
    let discussion = cached?.linkedDiscussionPeerId.peerId.flatMap { view.peers[$0] }
    let address = channel?.usernames.first(where: \.isActive)?.username ?? channel?.username
    let plan = PeerInfoStructure.record("channelProfile", [
        "connectAllowed": .bool(arguments.context.appConfiguration.getBoolValue("starref_connect_allowed", orElse: false)),
        "broadcast": .bool(channel?.isChannel == true), "canPost": .bool(channel?.groupAccess.canPostMessages == true),
        "signing": .bool(flags.contains(.messagesShouldHaveSignatures)), "blockedCount": cached?.participantsSummary.kickedCount.map { .int(Int($0)) } ?? .null,
        "left": .bool(channel?.participationStatus == .left), "participants": .bool(cached?.flags.contains(.canDisplayParticipants) == true),
        "memberCount": cached?.participantsSummary.memberCount.map { .int(Int($0)) } ?? .null, "adminCount": cached?.participantsSummary.adminCount.map { .int(Int($0)) } ?? .null,
        "addMembers": .bool(channel?.groupAccess.canAddMembers == true), "sidebar": .bool(arguments.sidebar), "member": .bool(channel?.participationStatus == .member), "canReport": .bool(channel?.groupAccess.canReport == true),
        "fieldLayout": .int(LoomSkinHost.token("profileFieldLayout", screen: "peerinfo.root") ?? 0),
        "community": .bool(channel?.linkedCommunityId != nil), "address": address.map(Value.string) ?? .null, "linkedMonoforum": .bool(directMessages),
        "welcomeText": draft?.welcomeText.map(Value.string) ?? .null, "hasWelcome": .bool(cached?.flags.contains(.hasWelcomeMessages) == true),
        "linkedAddress": discussion?.addressName.map(Value.string) ?? .null, "linkedTitle": discussion.map { .string($0.displayTitle) } ?? .null,
        "inviteCount": .int(Int(inviteLinksCount)), "level": .int(Int(channel?.approximateBoostLevel ?? 0)),
        "editName": draft?.editingName.map(Value.string) ?? .null, "editDescription": draft.map { .string($0.editingDescriptionText) } ?? .null,
        "reactions": draft == nil ? .null : .string(peerInfoReactionTitle(cached?.reactionSettings.knownValue?.allowedReactions, availableReactions: availableReactions, showsAllWhenEverythingEnabled: true)),
        "translated": .bool(draft?.autoTranslate ?? channel?.flags.contains(.autoTranslateEnabled) == true), "translateLevel": .int(Int(arguments.context.appConfiguration.channelAutotranslationLevel)),
        "datacenter": .int(Int(cached?.statsDatacenterId ?? 0)), "missing": .bool(channel == nil), "editing": .bool(draft != nil),
        "creator": .bool(creator), "admin": .bool(channel?.adminRights != nil),
        "changeInfo": .bool(channel?.hasPermission(.changeInfo) == true),
        "adminCanChangeInfo": .bool(channel?.adminRights?.rights.contains(.canChangeInfo) == true),
        "invite": .bool(channel?.canInviteUsers == true), "requests": .int(Int(joinRequestsCount)),
        "welcome": .bool(channel?.hasPermission(.manageWelcomeMessages) == true),
        "scam": .bool(channel?.isScam == true), "fake": .bool(channel?.isFake == true),
        "about": cached?.about.map(Value.string) ?? .null, "usernames": .bool(channel.map { !peerInfoProfileUsernames($0).isEmpty } == true),
        "showId": .bool(FastSettings.canViewPeerId), "verified": .bool(channel != nil && (channel?.isVerified == true || cached?.verification != nil)),
        "stats": .bool(cached?.flags.contains(.canViewStats) == true),
        "tonAllowed": .bool(canSeeTon), "starsAllowed": .bool(canSeeStars), "hasRevenue": .bool(stars != nil || ton != nil),
        "loaded": .bool(mediaTabsData.loaded && arguments.mediaController() != nil), "collections": .int(mediaTabsData.collections.count)
    ], environment: PeerInfoPresentationLocalization.shared)
    return ManagedInfoEntry.rows(plan, view: view, peer: channel, arguments: arguments, media: mediaTabsData, availableReactions: availableReactions, stories: stories,
                                 ton: ton?.fullyFormatted, stars: stars?.fullyFormatted, mutedByDefault: mutedByDefault)
}
