#if canImport(CoreGraphics)
import CoreGraphics
#endif
import AppAnalytics
import ChatCore
import Foundation
import FeatureNavigation
import InAppSettings
import InputDataUI
import LoomCore
import LoomAppKit
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

struct PeerInfoHeaderEffect {
    let run: () -> Void
    var pending: PeerInfoHeaderPendingAction? = nil
}

struct PeerInfoHeaderActionSet {
    static let empty = PeerInfoHeaderActionSet(buttons: [], effects: [:], tileHeight: nil, accent: "")

    let buttons: [LoomRecord]
    let effects: [String: PeerInfoHeaderEffect]
    let tileHeight: Value?
    let accent: String
    var folders: Signal<[PeerFolderChoice], NoError>? = nil
    var sharing: ((String, Bool?) -> Void)? = nil

    func effect(_ entry: LoomRecord?) -> PeerInfoHeaderEffect? { entry?["action"]?.asString.flatMap { effects[$0] } }
}

final class PeerInfoPageHeaderActions {
    private var folders: [PeerFolderChoice] = []
    private var actions = PeerInfoHeaderActionSet.empty
    private var analytics: AnalyticsScreen = .peerInfo
    private var menu: [(PeerInfoHeaderEffect?, AnalyticsMenuItems.PeerInfoMore?)]?
    private var confirmed: (index: Int, action: PeerInfoHeaderPendingAction)?
    private let works = PeerInfoWorks()

    func record(_ header: PeerInfoPageHeaderRow) -> Value {
        let layout = header.layout
        actions = header.headerActions
        analytics = layout["analytics"]?.asString.flatMap(AnalyticsScreen.init(rawValue:)) ?? .peerInfo
        return .record([
            "buttons": .list(actions.buttons.map(Value.record)), "columnWidth": layout["column"] ?? .null,
            "ink": layout["actionInk"] ?? .null, "accent": .string(actions.accent)
        ])
    }

    func cancelPending() { works.cancelAll() }
    func clear() { actions = .empty }
    private func button(_ index: Int) -> LoomRecord? { actions.buttons.indices.contains(index) ? actions.buttons[index] : nil }

    func sharing(_ args: [Value]) {
        guard args.count == 2, let peer = args[0].asString else { return }
        if case let .bool(enabled) = args[1] { actions.sharing?(peer, enabled) }
        else if args[1] == .null { actions.sharing?(peer, nil) }
    }

    func menuOpened(_ args: [Value]) {
        guard let index = args.first?.asInt, let button = self.button(index) else { return }
        self.menu = (button["subItems"]?.asList ?? []).map { value in
            guard case let .record(item) = value else { return (nil, nil) }
            return (self.actions.effect(item), item["analytics"]?.asString.flatMap(AnalyticsMenuItems.PeerInfoMore.init(rawValue:)))
        }
        let via: AnalyticsValues.Via = Platform.current.input.nativeEvent?.type == .rightMouseDown ? .rightClick : .click
        Analytics.shared.send(AnalyticsEvents.menuOpen(menu: .peerInfoMore, screen: self.analytics, via: via))
    }

    func request(_ name: String, _ args: [Value], _ call: LoomCall) {
        switch name {
        case "headerFolders":
            guard let signal = actions.folders else { return call.reply(.list([])) }
            _ = (signal |> deliverOnMainQueue).start(next: { [weak self] choices in
                self?.folders = choices
                call.reply(.list(choices.map { .record(["title": .string($0.title), "included": .bool($0.included), "enabled": .bool($0.enabled)]) }))
            })
        case "headerFolderPick":
            if let i = args.first?.asInt, folders.indices.contains(i) { folders[i].pick() }
            folders = []
            call.reply(.null)
        case "headerTap":
            guard let index = args.first?.asInt, let effect = self.actions.effect(self.button(index)) else { return call.reply(.null) }
            self.works.perform(call) { effect.run() }
        case "headerWait":
            works.wait(call, args.first?.asInt)
        case "confirmAction":
            guard let index = args.first?.asInt, let pending = actions.effect(button(index))?.pending else { return call.reply(.bool(false)) }
            self.confirmed = nil
            pending.confirm { [weak self] confirmed in
                if confirmed { self?.confirmed = (index, pending) }
                call.reply(.bool(confirmed))
            }
        case "runAction":
            guard let index = args.first?.asInt, let confirmed = self.confirmed, confirmed.index == index else {
                return call.fail(.string("failed"))
            }
            self.confirmed = nil
            call.complete(confirmed.action.run())
        case "headerPick":
            guard let row = args.first?.asInt, let menu = self.menu, menu.indices.contains(row) else { return call.reply(.null) }
            let (effect, event) = menu[row]
            self.menu = nil
            if let event { Analytics.shared.send(AnalyticsEvents.menuSelect(peerInfoMore: event, screen: self.analytics)) }
            self.works.perform(call) { effect?.run() }
        default: call.reply(.null)
        }
    }
}

func peerInfoHeaderActions<Context: AccountContextProtocol>(
    arguments: PeerInfoArguments<Context>, peerView: PeerView, peer: Peer?, threadId: Int64?,
    usesProfileLayout: Bool, profileBandWidth: CGFloat, colored: Bool, accent: String, mutedByDefault: Bool,
    translate: @escaping () -> Void, width: CGFloat, theme: TelegramPresentationTheme
) -> PeerInfoHeaderActionSet {
    let context = arguments.context, user = peer as? TelegramUser, group = peer as? TelegramGroup, channel = peer as? TelegramChannel
    let userArguments = arguments as? UserInfoArguments<Context>, groupArguments = arguments as? GroupInfoArguments<Context>
    let channelArguments = arguments as? ChannelInfoArguments<Context>
    let topicArguments = arguments as? TopicInfoArguments<Context>, topic = topicArguments?.threadData
    let cachedUser = peerView.cachedData as? CachedUserData, cachedGroup = peerView.cachedData as? CachedGroupData
    let cachedChannel = peerView.cachedData as? CachedChannelData
    let access = peer?.groupAccess, bot = user?.botInfo
    let other = peer.map { $0.id != context.peerId } ?? false
    let baseMuted = peerView.notificationSettings?.isRemovedFromTotalUnreadCount(default: mutedByDefault)
    let translationHidden = cachedUser?.flags.contains(.translationHidden)
        ?? cachedGroup?.flags.contains(.translationHidden) ?? cachedChannel?.flags.contains(.translationHidden) ?? false
    let walletPlatform: Bool = { if #available(macOS 10.15, *) { return true }; return false }()
    let address = peer?.addressName, peerId = peerView.peerId
    let directory = usesProfileLayout && LoomSkinHost.token("profileMediaList", screen: "peerinfo.root") == 1
    let contactMenu = directory && other && bot == nil && peerView.peerIsContact && peerView.peerId == user?.id
    let chatMenu = directory && threadId == nil && (group != nil || channel?.isMonoForum == false)
    let canExport = (contactMenu || chatMenu) && FeatureHiddenChatsHooks.context(for: context.account).current.allowsActivity(from: peerView.peerId) && peer.map { ChatNavigationHooks.shared.canExportChat($0, peerView.cachedData) } == true
    let facts: LoomRecord = [
        "editStories": .bool(channel?.adminRights?.rights.contains(.canEditStories) == true), "direct": .bool(access?.canManageDirect == true),
        "revenue": .bool(cachedChannel?.flags.contains(.canViewRevenue) == true || cachedChannel?.flags.contains(.canViewStarsRevenue) == true),
        "postStories": .bool(channel?.adminRights?.rights.contains(.canPostStories) == true),
        "storiesDisabled": .bool(context.appConfiguration.getStringValue("stories_posting", orElse: "enabled") == "disabled"),
        "manageable": .bool(directory && profileMayEdit(peer, peerId: peerId, accountId: context.peerId)),
        "canExport": .bool(canExport), "autoDelete": .bool((contactMenu || chatMenu) && peer?.canManageDestructTimer == true),
        "profile": .bool(usesProfileLayout), "other": .bool(other), "colored": .bool(colored),
        "band": .double(profileBandWidth), "width": .double(width),
        "userArguments": .bool(userArguments != nil), "groupArguments": .bool(groupArguments != nil),
        "channelArguments": .bool(channelArguments != nil), "topicData": .bool(topic != nil),
        "directory": .bool(directory), "sidebar": .bool(arguments.sidebar), "openedFromChat": .bool(arguments.openedFromChat), "group": .bool(group != nil),
        "channel": .bool(channel != nil), "supergroup": .bool(peer?.isSupergroup == true),
        "gigagroup": .bool(channel?.flags.contains(.isGigagroup) == true), "broadcast": .bool(channel?.isChannel == true),
        "muted": baseMuted.map(Value.bool) ?? .null, "topicMuted": topic.map { .bool($0.notificationSettings.isMuted) } ?? .null,
        "thread": .bool(threadId != nil), "selfView": .bool(peerView.peerId == context.peerId),
        "secretView": .bool(peerView.peerId.namespace == Namespaces.Peer.SecretChat),
        "translationHidden": .bool(translationHidden), "translateChats": .bool(context.sharedContext.baseSettings.translateChats),
        "secret": .bool(peerView.peers[peerView.peerId] is TelegramSecretChat),
        "user": .bool(user != nil), "cached": .bool(cachedUser != nil), "bot": .bool(user?.isBot == true),
        "blocked": cachedUser.map { .bool($0.isBlocked) } ?? .null, "cachedBot": .bool(cachedUser?.botInfo != nil), "editableBot": .bool(bot?.flags.contains(.canEdit) == true),
        "verificationBot": .bool(user?.id == verifyCodePeerId),
        "worksWithGroups": .bool(bot?.flags.contains(.worksWithGroups) == true),
        "botCommands": .list(cachedUser?.botInfo?.commands.map { .string($0.text) } ?? []),
        "identity": .bool(user.map { !isServicePeer($0) && !$0.rawDisplayTitle.isEmpty } ?? false),
        "canCall": .bool(user?.canCall == true), "voice": .bool(cachedUser?.voiceCallsAvailable == true),
        "video": .bool(cachedUser?.videoCallsAvailable == true),
        "videoEnabled": .bool(user != nil && VideoCallsConfiguration(appConfiguration: context.appConfiguration).videoCallsSupport != .disabled),
        "report": .bool(user.map { peerInfoUserReportTarget($0, accountPeerId: context.peerId) != nil } ?? (access?.canReport == true)),
        "paidMessages": .bool(cachedUser?.sendPaidMessageStars != nil), "contact": .bool(peerView.peerIsContact),
        "phone": .bool(user?.phone != nil), "deleted": .bool(user?.isDeleted == true),
        "giftsDisallowed": .bool(cachedUser?.disallowedGifts == .All), "myCopyProtected": .bool(cachedUser?.flags.contains(.myCopyProtectionEnabled) == true),
        "walletPlatform": .bool(walletPlatform),
        "walletEnabled": .bool(user != nil && context.appConfiguration.getBoolValue("wallet_available", orElse: false)),
        "cloud": .bool(peerView.peerId.namespace == Namespaces.Peer.CloudUser),
        "support": .bool(user?.flags.contains(.isSupport) == true), "public": .bool(address.map { !$0.isEmpty } ?? false),
        "addMembers": .bool(access?.canAddMembers == true), "changeInfo": .bool(access?.canEditGroupInfo == true),
        "voiceChat": .bool(access?.canMakeVoiceChat == true), "creator": .bool(access?.isCreator == true),
        "admin": .bool(channel?.adminRights != nil), "trustedAdmin": .bool(peer?.isAdmin == true), "member": .bool(group?.membership == .Member || channel?.participationStatus == .member),
        "left": .bool(channel?.participationStatus == .left), "monoforum": .bool(channel?.linkedMonoforumId != nil),
        "mono": .bool(channel?.isMonoForum == true), "channelCache": .bool(cachedChannel != nil), "groupCache": .bool(cachedGroup != nil),
        "stats": .bool(cachedChannel?.flags.contains(.canViewStats) == true), "statsId": .int(Int(cachedChannel?.statsDatacenterId ?? 0)),
        "channelGifts": .bool(cachedChannel?.flags.contains(.starGiftsAvailable) == true),
        "discussion": .bool(cachedChannel?.linkedDiscussionPeerId.peerId != nil),
    ]
    let images = InputDataUIHooks.shared.loomEnvironment(theme)?.context.theme
    let scale = max(1, images?.imageScale ?? 1)
    guard let runtime = try? PeerInfoStructure.makeRuntime(document: "peer.info.header-policy", environment: PeerInfoPresentationLocalization.shared),
          runtime.handle("commands", [.record(facts)]), case let .record(plan)? = runtime.value(of: "result") else { return .empty }
    runtime.imageSizes = { name in images?.images?(name).map { CGSize(width: CGFloat($0.width) / scale, height: CGFloat($0.height) / scale) } }
    let muted = plan["muted"] == .bool(true)
    let direct: [String: (() -> Void)?] = [
        "manage": { arguments.getController?()?.update(with: .Edit) },
        "setAccountPhoto": { _ = arguments.getController?()?.page?.handle("setAccountPhoto") },
        "addStory": {
            if channel != nil { _ = LoomScreens.present("stories.creation", context: context, native: ["initialSender": String(peerId.toInt64())], style: .fade, window: context.window) }
            else { AppActions.perform(.featureShowStoryCreator, context, (context.window, nil)) }
        },
        "messageUser": userArguments?.sendMessage, "secretChat": userArguments?.startSecretChat, "shareContact": userArguments?.shareContact,
        "voiceCall": userArguments.map { arguments in { arguments.call(false) } }, "videoCall": userArguments.map { arguments in { arguments.call(true) } },
        "addBotToGroup": userArguments?.botAddToGroup, "settings": userArguments?.botSettings, "help": userArguments?.botHelp,
        "privacy": userArguments?.botPrivacy, "reportBot": userArguments?.reportBot, "mute": { arguments.toggleNotifications(muted) },
        "archiveStories": arguments.archiveStories, "translate": translate, "search": arguments.searchChat,
        "report": groupArguments?.report ?? channelArguments?.report, "leave": groupArguments?.delete ?? channelArguments?.delete,
        "deleteGroup": groupArguments.map { arguments in { arguments.delete(force: true) } },
        "openChannel": channelArguments?.open_channel, "joinChannel": channelArguments?.join_channel ?? { ChatCore.joinChannel(context: context, peerId: peerId) }, "giftChannel": channelArguments?.giftPremium,
        "shareChannel": channelArguments?.share, "shareTopic": topicArguments?.share,
        "boostGroup": access.map { access in { arguments.boosts(access) } }, "boostChannel": access.map { access in { arguments.boosts(access) } },
        "boostStats": { _ = arguments.pushLoomScreen("channel.booststats", native: ["peerId": peerId, "isGroup": peer?.isSupergroup == true]) },
        "revenue": cachedChannel.map { c in { arguments.openStats(canSeeTon: c.flags.contains(.canViewRevenue), canSeeStars: c.flags.contains(.canViewStarsRevenue)) } },
        "basicVoiceChat": cachedGroup.map { cached in { arguments.makeVoiceChat(cached.activeCall, callJoinPeerId: cached.callJoinPeerId) } },
        "liveStream": cachedChannel.map { cached in { arguments.makeVoiceChat(cached.activeCall, callJoinPeerId: cached.callJoinPeerId) } },
    ]
    func effect(_ id: String, _ action: LoomRecord) -> PeerInfoHeaderEffect? {
        if let body = direct[id == "editInfo" ? "manage" : id == "channelVoiceChat" ? "liveStream" : id] { return body.map { PeerInfoHeaderEffect(run: $0) } }
        if id == "blockUser" || id == "blockBot", let user, let userArguments {
            let blocked = action["targetBlocked"] == .bool(true)
            let bot = id == "blockBot"
            let pending = PeerInfoHeaderPendingAction(confirm: { userArguments.confirmBlocked(peer: user, blocked, $0) }, run: {
                let request = userArguments.blockedRequest(peer: user, blocked)
                userArguments.openRestartedBot(peer: user, blocked, bot)
                return request
            })
            return PeerInfoHeaderEffect(run: { userArguments.updateBlocked(peer: user, blocked, bot) }, pending: pending)
        }
        return composite(id).map { PeerInfoHeaderEffect(run: $0) }
    }
    func composite(_ id: String) -> (() -> Void)? {
        switch id {
        case "autoDelete": return { LoomScreens.open("settings.chatautodelete", context: context, state: ["onlyDelete": .bool(true), "peerId": .string(String(peerId.toInt64()))], presentation: .modal) }
        case "exportHistory": return peer.map { peer in { ChatNavigationHooks.shared.showChatExport(context, peer) } }
        case "reportUser": return user.flatMap { user in userArguments.map { a in { a.reportUser(user) } } }
        case "giftUser":
            guard let userArguments, let cachedUser else { return nil }
            return { userArguments.giftPremium(cachedUser.birthday?.isEligble == true) }
        case "sendMoney":
            guard let user, #available(macOS 10.15, *) else { return nil }
            return {
                guard AppActions.perform(.peerInfoHasWallet, context) == true else { return }
                PeerInfoAppActions.sendMoneyObserved(context, user, analyticsContext: arguments.captureAnalyticsContext())
            }
        case "enableSharing", "disableSharing":
            guard let user, let cachedUser, let userArguments else { return nil }
            return {
                let enabled = cachedUser.flags.contains(.myCopyProtectionEnabled)
                userArguments.notice("sharing", [.record([
                    "peer": .string(String(user.id.toInt64())), "name": .string(user.displayTitle), "premium": .bool(context.isPremium),
                    "enabled": .bool(enabled), "restricted": .bool(cachedUser.flags.contains(.copyProtectionEnabled)),
                    "promptCount": enabled ? .null : .int(FastSettings.disableSharingModalShownCountAndIncrement())
                ])])
            }
        case "shareBot": return address.flatMap { address in userArguments.map { a in { a.botShare(address) } } }
        case "addMembers":
            if let channelArguments { return { channelArguments.visibilitySetupDisposable.set(selectForumMembers(context: context, peerId: peerId)) } }
            return groupArguments.map { a in { a.addMember(access?.canCreateInviteLink == true) } }
        case "groupStats", "groupStatsFallback":
            return cachedChannel == nil ? nil : groupArguments?.stats
        case "channelStats":
            guard let channelArguments, let cachedChannel else { return nil }
            let flags = cachedChannel.flags
            return { channelArguments.stats(cachedChannel.statsDatacenterId, monetization: flags.contains(.canViewRevenue), stars: flags.contains(.canViewStarsRevenue)) }
        case "monoforum":
            guard let channelArguments, let id = channel?.linkedMonoforumId else { return nil }
            return { channelArguments.open_chat(id) }
        case "discussion":
            guard let channelArguments, let id = cachedChannel?.linkedDiscussionPeerId.peerId else { return nil }
            return { [weak channelArguments] in channelArguments?.peerChat(id) }
        default: return nil
        }
    }

    var effects: [String: PeerInfoHeaderEffect] = [:]
    for case let .record(action) in plan["actions"]?.asList ?? [] {
        if let id = action["id"]?.asString, let effect = effect(id, action) { effects[id] = effect }
    }
    let input: LoomRecord = ["plan": .record(plan), "runnable": .list(effects.keys.sorted().map(Value.string)), "profile": .bool(usesProfileLayout)]
    guard runtime.handle("buttons", [.record(input)]), case let .record(result)? = runtime.value(of: "result") else { return .empty }
    var buttons: [LoomRecord] = []
    for case let .record(button) in result["buttons"]?.asList ?? [] { buttons.append(button) }
    return PeerInfoHeaderActionSet(buttons: buttons, effects: effects, tileHeight: result["tileH"] == .null ? nil : result["tileH"],
                                   accent: accent, folders: contactMenu ? user.flatMap { AppActions.perform(.featurePeerFolders, context, $0) } : nil, sharing: { peer, enabled in
        guard let user, let userArguments, peer == String(user.id.toInt64()) else { return }
        if let enabled { userArguments.toggleCopyProtection(enabled) }
        else { AppActions.perform(.peerInfoShowDisableSharingModal, context, (user.id, userArguments.toggleCopyProtection)) }
    })
}
