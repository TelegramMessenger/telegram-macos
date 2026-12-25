import ChatPermissions
import ChatCore; import ChatModeTypes
import Foundation
import Postbox
import TelegramCore

import SwiftSignalKit
import HostedRows
import LoomUI; import FoundationUtils
import InAppSettings
import InputDataUI
import LoomCore
import TelegramContext
import TelegramScreenBackend
import TelegramTheme
import TelegramUtils

extension AddGroupMemberError {
    var channelError: AddChannelMemberError {
        switch self {
        case .generic, .groupFull: return .generic
        case let .privacy(result): return .restricted(result?.forbiddenPeers.first)
        case .notMutualContact: return .notMutualContact
        case .tooManyChannels: return .tooMuchJoined
        }
    }
}

enum TopicsLimitedReason: Equatable {
    case participants(Int)
    case discussion
}

public func selectForumMembers<Context: AccountContextProtocol>(context: Context, peerId: PeerId) -> Disposable {
    performForumAction(context: context, peerId: peerId, view: nil, action: "invite")
}

public func performForumAction<Context: AccountContextProtocol>(context: Context, peerId: PeerId, view: PeerView?, action: String) -> Disposable {
    let arguments = GroupInfoArguments(context: context, peerId: peerId, state: PeerInfoManagedState(), pushViewController: { LoomScreens.open($0, in: context.bindings.rootNavigation()) }, pullNavigation: { context.bindings.rootNavigation() }, mediaController: { nil })
    switch action {
    case "manage": PeerInfoSession.push(navigation: context.bindings.rootNavigation(), context: context, peerId: peerId, initialState: .Edit)
    case "invite": arguments.addMember(true)
    case "boost": arguments.showBoostModal()
    case "video":
        let cached = view?.cachedData as? CachedChannelData
        arguments.makeVoiceChat(cached?.activeCall, callJoinPeerId: cached?.callJoinPeerId)
    case "report": arguments.report()
    case "leave": arguments.delete()
    case "join": ChatCore.joinChannel(context: context, peerId: peerId)
    default: return EmptyDisposable
    }
    return ActionDisposable { withExtendedLifetime(arguments) {} }
}

func peerInfoInvitesToChannel(_ peer: Peer) -> Bool {
    peer is TelegramChannel
}

enum PeerInfoMemberInviteFailure: Equatable {
    case none
    case privacy(ids: [PeerId], forbidden: [TelegramForbiddenInvitePeer])
    case bot(PeerId)
}

func peerInfoMemberInviteFailure(_ errors: [(PeerId, AddChannelMemberError)]) -> PeerInfoMemberInviteFailure {
    var privacyIds: [PeerId] = []
    var forbidden: [TelegramForbiddenInvitePeer] = []
    var firstBot: PeerId?
    for (id, error) in errors {
        switch error {
        case let .restricted(peer):
            privacyIds.append(id)
            if let peer { forbidden.append(peer) }
        case .notMutualContact, .limitExceeded, .tooMuchJoined, .generic, .kicked: privacyIds.append(id)
        case let .bot(peerId): firstBot = firstBot ?? peerId
        case .botDoesntSupportGroups, .tooMuchBots: break
        }
    }
    if !privacyIds.isEmpty { return .privacy(ids: privacyIds, forbidden: forbidden) }
    return firstBot.map(PeerInfoMemberInviteFailure.bot) ?? .none
}

private func loadOptionalPeer(_ peerId: PeerId?, context: any AccountContextProtocol) -> Signal<Peer?, NoError> {
    peerId.map { context.engine.profileLoadedPeer($0) |> map(Optional.init) } ?? .single(nil)
}

private func prepareChatAndInfo<Context: AccountContextProtocol>(peer: Peer, context: Context, navigation: LoomNavigationHost, beforeLoading: () -> Void = {}, completion: @escaping (LoomNavigationHost?, LoomScreenHost, LoomScreenHost) -> Void) {
    var chat: LoomScreenHost? = LoomScreens.controller("chat.screen", context: context, state: ["peerId": .int(Int(peer.id.toInt64()))]) as? LoomScreenController
    beforeLoading()
    chat!.navigationController = navigation
    chat!.loadViewIfNeeded(navigation.bounds)
    var info: LoomScreenHost? = PeerInfoSession(context: context, peer: peer).makePage()
    info!.navigationController = navigation
    info!.loadViewIfNeeded(navigation.bounds)
    let ready = combineLatest(queue: .mainQueue(), chat!.ready.get() |> filter { $0 } |> take(1), info!.ready.get() |> filter { $0 } |> take(1))
    _ = ready.start(completed: { [weak navigation] in
        if let c = chat, let i = info { completion(navigation, c, i) }
        chat = nil
        info = nil
    })
}

final class GroupInfoArguments<Context: AccountContextProtocol>: PeerInfoManagedArguments<Context> {
    private let addMemberDisposable = MetaDisposable()
    private let reportPeerDisposable = MetaDisposable()

    func visibilitySetup() {
        manageStep?(.changeType)
        guard let page = LoomScreens.controller("channel.visibility", context: context, state: ["peerId": .string(String(peerId.toInt64())), "isChannel": false, "canOpenLink": .bool(linksManager.raw != nil)]) as? LoomScreenController else { return }
        page.onResult = { [weak self, weak page] result in
            guard let self else { return }
            self.visibilitySetupDisposable.set((loadOptionalPeer(Int64(result.text).map(PeerId.init), context: self.context) |> deliverOnMainQueue).start(next: { [weak self, weak page] peer in
                if let peer { self?.changeControllers(peer) }
                page?.navigationController?.back()
            }))
        }
        pushViewController(page)
    }

    func openReactions(allowedReactions: PeerAllowedReactions?) {
        manageStep?(.openReactions)
        pushLoomScreen("peerinfo.reactions", state: ["peer": .string(String(peerId.toInt64()))], native: ["allowed": allowedReactions as Any])
    }

    private func changeControllers(_ peer: Peer?) {
        guard let navigation = pullNavigation() else { return }
        guard let peer else { navigation.back(); return }
        prepareChatAndInfo(peer: peer, context: context, navigation: navigation, beforeLoading: { navigation.removeAll() }) { nav, chat, info in
            guard let nav else { return }
            nav.stackInsert(nav.empty, at: 0)
            nav.stackInsert(chat, at: 1)
            nav.stackInsert(info, at: 2)
            nav.stackInsert(nav.controller, at: 3)
            nav.back()
        }
    }

    func report() {
        let context = self.context
        let peerId = self.peerId
        let pendingWork = PeerInfoWork.current
        let report = PeerInfoUIHooks.shared.selectReportReason(context) |> map { value -> (LoomScreenHost?, ReportReasonValue) in
            if case .fake = value.reason { return (nil, value) }
            return (LoomScreens.controller("chat.screen", context: context, state: ["peerId": .int(Int(peerId.toInt64()))], native: ["action": ChatInitialAction.selectToReport(reason: value) as Any]) as? LoomScreenController, value)
        } |> deliverOnMainQueue
        reportPeerDisposable.set(report.start(next: { [weak self] controller, value in
            if let controller {
                self?.pushViewController(controller)
            } else {
                let notice = self?.notice
                LoomScreens.open("report.details", context: context, state: ["comment": .string(value.comment)], presentation: .modal) { result in
                    guard let comment = result.asString else { return }
                    _ = peerInfoWork(context.engine.peers.reportPeer(peerId: peerId, reason: value.reason, message: comment), work: pendingWork, window: context.window).start(completed: {
                        notice?("channelReported", [])
                    })
                }
            }
        }))
    }

    func preHistorySetup() {
        manageStep?(.toggleHistoryVisible)
        let context = self.context
        var complete: ((PeerId?) -> Void)? = { [weak self] resultPeerId in
            _ = (loadOptionalPeer(resultPeerId, context: context) |> deliverOnMainQueue).start(next: { [weak self] in self?.changeControllers($0) })
        }
        pushLoomScreen("peerinfo.prehistory", state: ["group": .bool(peerId.namespace == Namespaces.Peer.CloudGroup)], native: ["peerId": peerId]) { result in
            let finish = complete
            complete = nil
            finish?(PeerId(loomArgument: result))
        }?.onDeinit = { complete?(nil) }
    }

    func openForumSettings(_ limit: TopicsLimitedReason?) {
        switch limit {
        case let .participants(minimum)?: return notice("topicsLimited", [.int(minimum)])
        case .discussion?: return notice("topicsLimited", [.null])
        case nil: break
        }
        manageStep?(.toggleForum)
        let upgrade = upgradeToSupergroup()
        weak var settings: LoomScreenHost?
        guard let navigation = pullNavigation() else { return }
        let upgraded: (PeerId) -> Void = { [weak navigation] peerId in
            guard let navigation, let settings, navigation.controller === settings else { return }
            upgrade(peerId) { [weak navigation] in
                if let navigation { LoomScreens.open(settings, in: navigation, animated: false, style: ViewControllerStyle.none) }
            }
        }
        settings = LoomScreens.open("forum.settings", context: context, state: ["peerId": .string(String(peerId.toInt64()))], presentation: .push, navigation: navigation, onResult: { value in
            if let id = Int64(value.text) { upgraded(PeerId(id)) }
        }) as? LoomScreenHost
    }

    func blacklist() {
        manageStep?(.openPermissions)
        pushLoomScreen("peer.permissions", native: ["peerId": peerId])
    }

    func stats() {
        if peer?.isSupergroup == true {
            pushLoomScreen("stats.sections", native: ["peerId": peerId, "isChannel": false, "analyticsContext": captureAnalyticsContext()])
        } else if let controller = LoomScreens.controller("statistics.groups", context: context, native: ["peerId": peerId, "analyticsContext": captureAnalyticsContext()]) as? LoomScreenHost {
            pushViewController(controller)
        }
    }

    private func upgradeToSupergroup() -> (PeerId, @escaping () -> Void) -> Void {
        return { [weak self] upgradedPeerId, f in
            guard let self, let navigation = self.pullNavigation() else { return }
            let context = self.context
            _ = (context.engine.profileLoadedPeer(upgradedPeerId) |> deliverOnMainQueue).start(next: { [navigation] peer in
                prepareChatAndInfo(peer: peer, context: context, navigation: navigation) { nav, chat, info in
                    guard let nav else { return }
                    nav.removeAll()
                    LoomScreens.open(chat, in: nav, animated: false, style: ViewControllerStyle.none)
                    LoomScreens.open(info, in: nav, animated: false, style: ViewControllerStyle.none)
                    f()
                }
            })
        }
    }

    func addMember(_ canInviteByLink: Bool) {
        let upgradeToSupergroup = self.upgradeToSupergroup()
        let context = self.context
        let peerId = self.peerId
        let refreshRows: () -> Void = { [weak self] in self?.updateState { _ in } }

        func confirm(_ memberIds: [PeerId]) -> Signal<Bool, NoError> {
            func ask(_ text: String) -> Signal<Bool, NoError> {
                LoomAppUI.confirmed(text, ok: L.peerInfo.confirmAdd, for: context.window)
            }
            if memberIds.count == 1, let first = memberIds.first {
                return context.engine.profileLoadedPeer(first) |> deliverOnMainQueue |> mapToSignal { ask(L.peerInfo.confirmAddMember($0.displayTitle)) }
            }
            return ask(L.peerInfo.confirmAddMembers1(memberIds.count))
        }

        typealias Failures = [(PeerId, AddChannelMemberError)]
        func add(_ memberIds: [PeerId]) -> Signal<Failures, NoError> {
            context.account.postbox.multiplePeersView(memberIds + [peerId]) |> take(1) |> deliverOnMainQueue |> mapToSignal { view -> Signal<Failures, NoError> in
                refreshRows()
                guard let peer = view.peers[peerId] else { return .complete() }
                if peer.isGroup, let memberId = memberIds.first {
                    let result: Signal<Failures, AddGroupMemberError> = context.engine.peers.addGroupMember(peerId: peerId, memberId: memberId) |> deliverOnMainQueue |> map { _ in [] }
                    return result |> `catch` { .single([(memberId, $0.channelError)]) }
                }
                if peerInfoInvitesToChannel(peer) {
                    return context.peerChannelMemberCategoriesContextsManager.addMembersAllowPartial(peerId: peerId, memberIds: memberIds) |> deliverOnMainQueue
                }
                return .complete()
            }
        }

        let selectedMembers = getCachedDataView(peerId: peerId, postbox: context.account.postbox) |> take(1) |> deliverOnMainQueue |> mapToSignal { [self] cachedData -> Signal<[PeerId], NoError> in
            let excluded = (cachedData as? CachedChannelData).map { Array($0.peerIds) } ?? (cachedData as? CachedGroupData).map { Array($0.peerIds) } ?? []
            let openInviteLinks: ((Int) -> Void)? = canInviteByLink ? { [weak self] _ in self?.showInviteLinks() } : nil
            return LoomPeerPicker.present(window: context.window, context: context, title: L.peerInfo.addMember, source: .contacts(settings: [.contacts, .remote], excludePeerIds: excluded, linkInvation: openInviteLinks), limit: peerId.namespace == Namespaces.Peer.CloudGroup ? 1 : 100, confirmation: confirm)
        }
        let notice = self.notice
        addMemberDisposable.set((selectedMembers |> deliverOnMainQueue |> mapToSignal(add)).start(next: { errors in
            refreshRows()
            switch peerInfoMemberInviteFailure(errors) {
            case let .privacy(ids, forbidden):
                LoomScreens.open("invite.privacyLimited", context: context, state: ["peerId": .int(Int(peerId.toInt64())), "ids": .list(ids.map { .int(Int($0.toInt64())) })], native: ["forbidden": forbidden], presentation: .modal)
            case let .bot(memberId):
                _ = (context.account.postbox.transaction { $0.getPeer(peerId) } |> deliverOnMainQueue).start(next: { peer in
                    guard let peer = peer as? TelegramChannel else { notice("errorAlert", []); return }
                    guard peer.hasPermission(.addAdmins) else { notice("addBotNoRights", []); return }
                    LoomAppUI.ask(L.channel.addBotErrorHaveRights, ok: L.channel.addBotAsAdmin, for: context.window) { answer in
                        guard answer.ok else { return }
                        if let controller = LoomScreens.modal("channel.admin", context: context, native: ["peerId": peerId, "adminId": memberId, "upgradedToSupergroup": upgradeToSupergroup]) {
                            LoomScreens.present(controller, for: context.window)
                        }
                    }
                })
            case .none:
                break
            }
        }))
    }

    func setGroupStickerset() {
        manageStep?(.openStickers)
        pushLoomScreen("channel.groupstickerset", state: ["peerId": .string(String(peerId.toInt64()))])
    }

    deinit {
        addMemberDisposable.dispose()
        updatePhotoDisposable.dispose()
        reportPeerDisposable.dispose()
        visibilitySetupDisposable.dispose()
    }
}

struct GroupInfoEntry<Context: AccountContextProtocol>: PeerInfoPlannedRow {
    enum Content: Equatable {
        case info(editingState: Bool, updatingPhotoState: PeerInfoUpdatingPhotoState?, mutedByDefault: Bool, view: PeerInfoEntryHeader)
        case input
        case scam(title: String, text: String)
        case about(text: String)
        case addressName(name: [UserInfoAddress])
        case verifiedInfo(value: PeerVerification?)
        case peerId(value: String)
        case balance(stars: String, canSeeStars: Bool)
        case groupTypeSetup, inviteLinks, requests, linkedChannel
        case reactions(text: String, allowedReactions: PeerAllowedReactions?)
        case welcomeMessages
        case color(peer: PeerEquatable)
        case groupAboutDescription, groupStickerset, preHistory
        case toggleForum(limit: TopicsLimitedReason?)
        case forumInfo, members, administrators, recentActions, permissions, blocked, leave
        case media(PeerInfoEntryMedia)
        case addToCommunity
        case community(communityId: PeerId)
        case removeFromCommunity(communityId: PeerId)
        case section
    }

    let placement: PeerInfoPlacement
    let content: Content

    func item<C: AccountContextProtocol>(initialSize: NSSize, arguments: PeerInfoArguments<C>) -> HostedRowItem {
        let arguments = arguments as! GroupInfoArguments<Context>
        let sid = stableId.hashValue
        let actionCardTheme: PeerInfoRowTheme? = (arguments.state as! PeerInfoManagedState).editingState == nil ? .init(cardLayout: PeerInfoCardAppearance.cardLayout) : nil
        switch content {
        case let .info(editable, updatingPhotoState, mutedByDefault, peerView):
            return PeerInfoProfileHeader(initialSize, stableId: sid, context: arguments.context, arguments: arguments, peerView: peerView.view, threadData: nil, threadId: nil, viewType: viewType, editing: editable, updatingPhotoState: updatingPhotoState, updatePhoto: arguments.selectAvatar, giftsContext: arguments.getStarGiftsContext?(), mutedByDefault: mutedByDefault)
        case let .scam(title, text):
            return PeerInfoSharedRows.scam(initialSize, stableId: sid, title: title, text: text, viewType: viewType, context: arguments.context)
        case let .about(text):
            return PeerInfoSharedRows.about(initialSize, stableId: sid, label: L.peerInfo.info, text: text, viewType: viewType, arguments: arguments)
        case let .addressName(value):
            return PeerInfoProfileTextRow.username(initialSize, stableId: sid, addresses: value, viewType: viewType, arguments: arguments) { arguments.showShareLink($0) }
        case let .peerId(value):
            return PeerInfoProfileTextRow.peerId(initialSize, stableId: sid, value: value, viewType: viewType, arguments: arguments)
        case .input:
            return PeerInfoLoomEditEntry.fieldItem(initialSize, stableId: sid, field: editField, arguments: arguments)
        case let .verifiedInfo(value):
            return PeerInfoProfileTextRow.verification(initialSize, stableId: sid, value: value, fallback: L.peerInfo.verificationInfoGroup, viewType: viewType)
        case let .balance(stars, canSeeStars):
            return PeerInfoSharedRows.balance(initialSize, stableId: sid, ton: nil, stars: stars, canSeeTon: false, canSeeStars: canSeeStars, viewType: viewType, arguments: arguments, customTheme: actionCardTheme)
        case .preHistory: return editorAction(initialSize, arguments.preHistorySetup)
        case let .toggleForum(limit):
            return PeerInfoActionRowItem(initialSize, stableId: sid, name: editorTitle, type: .nextContext(""), viewType: viewType, action: { arguments.openForumSettings(limit) }, enabled: limit == nil, disabledAction: { arguments.openForumSettings(limit) })
        case .forumInfo:
            return PeerInfoEditFooterItem(initialSize, stableId: sid, kind: .topicsFooter, text: editorTitle, viewType: viewType)
        case .groupAboutDescription:
            return PeerInfoEditFooterItem(initialSize, stableId: sid, kind: .aboutFooter, text: editorTitle, viewType: viewType)
        case .groupTypeSetup: return editorAction(initialSize, arguments.visibilitySetup)
        case let .reactions(text, allowedReactions):
            return editorAction(initialSize, { arguments.openReactions(allowedReactions: allowedReactions) }, type: .nextContext(text))
        case .linkedChannel: return editorAction(initialSize, arguments.setupDiscussion)
        case .groupStickerset: return editorAction(initialSize, arguments.setGroupStickerset)
        case .permissions: return editorAction(initialSize, arguments.blacklist)
        case .blocked: return editorAction(initialSize, arguments.blocked)
        case .members: return editorAction(initialSize, arguments.members)
        case .administrators: return editorAction(initialSize, arguments.admins)
        case .recentActions: return editorAction(initialSize, arguments.eventLog)
        case .inviteLinks: return editorAction(initialSize, arguments.openInviteLinks)
        case .requests: return editorAction(initialSize, arguments.openRequests)
        case .welcomeMessages: return editorAction(initialSize, arguments.openWelcomeMessages)
        case .leave: return editorAction(initialSize, arguments.delete)
        case let .color(peer):
            return editorAction(initialSize, { arguments.openNameColor(peer: peer.peer) }, type: .colorSwatches(PeerInfoAppActions.peerColors(peer.peer, context: arguments.context)))
        case let .media(media):
            return PeerInfoSharedRows.media(initialSize, stableId: sid, media: media, viewType: viewType, arguments: arguments)
        case .addToCommunity:
            return PeerInfoActionRowItem(initialSize, stableId: sid, name: L.groupInfo.addGroupToCommunity, nameColor: theme.colors.accent, type: .none, viewType: viewType, action: { [weak arguments] in arguments?.addToCommunity() })
        case let .community(communityId):
            return CommunityInfoRowItem(initialSize, stableId: sid, context: arguments.context, peerId: arguments.peerId, communityId: communityId, viewType: viewType, customTheme: actionCardTheme)
        case let .removeFromCommunity(communityId):
            return PeerInfoActionRowItem(initialSize, stableId: sid, name: L.groupInfo.removeGroupFromCommunity, nameColor: theme.colors.redUI, type: .none, viewType: viewType, action: { [weak arguments] in arguments?.removeFromCommunity(communityId) }, customTheme: actionCardTheme)
        case .section:
            return PeerInfoRowItem(initialSize, height: PeerInfoView<Context>.profileSectionSpacing, stableId: sid, viewType: .separator)
        }
    }
}

func groupInfoEntries<Context: AccountContextProtocol>(
    view: PeerView, arguments: PeerInfoArguments<Context>, mediaTabsData: PeerMediaTabsData, inviteLinksCount: Int32,
    joinRequestsCount: Int32, availableReactions: AvailableReactions?, revenueState: StarsRevenueStatsContextState?,
    mutedByDefault: Bool, resolveMainPeer: (PeerView, any AccountContextProtocol) -> Peer? = { peerInfoMainPeer($0, context: $1) }
) -> [PeerInfoEntry] {
    guard let group = resolveMainPeer(view, arguments.context), let arguments = arguments as? GroupInfoArguments<Context>,
          let state = arguments.state as? PeerInfoManagedState else { return [] }
    typealias Entry = GroupInfoEntry<Context>
    let basic = group as? TelegramGroup
    let channel = group as? TelegramChannel
    let cachedGroup = view.cachedData as? CachedGroupData
    let cachedChannel = view.cachedData as? CachedChannelData
    let summary = cachedChannel?.participantsSummary
    let linked = cachedChannel?.linkedDiscussionPeerId.peerId.flatMap { view.peers[$0] }
    let communityId = channel?.linkedCommunityId
    let access = group.groupAccess
    let draft = state.editingState
    let usernames = peerInfoProfileUsernames(group)
    let configuredForumMinimum = (arguments.context.appConfiguration.data?["forum_upgrade_participants_min"] as? Double).map(Int.init)
    let stars = revenueState?.stats?.balances.availableBalance
    let basicAdmin = basic.flatMap { group -> TelegramChatAdminRights? in
        if case let .admin(rights, _) = group.role { return rights }
        return nil
    }

    let hasDiscussion: Bool
    if case .known(.some)? = cachedChannel?.linkedDiscussionPeerId { hasDiscussion = true } else { hasDiscussion = false }
    let isMember: Bool
    if case .member? = channel?.participationStatus { isMember = true } else { isMember = false }

    let permissions: Value = (basic?.defaultBannedRights ?? channel?.defaultBannedRights).map { rights in
        .list(internal_allPossibleGroupPermissionList.map { .bool(!rights.flags.contains($0.0)) })
    } ?? .null
    let controller = arguments.mediaController()
    let plan = PeerInfoStructure.record("groupProfile", [
        "fieldLayout": .int(LoomSkinHost.token("profileFieldLayout", screen: "peerinfo.root") ?? 0),
        "hasAddress": .bool(basic.map { $0.usernames.contains(where: \.isActive) || $0.username != nil } ?? (group.addressName != nil)),
        "welcomeText": draft?.welcomeText.map(Value.string) ?? .null, "hasWelcome": .bool(cachedGroup?.flags.contains(.hasWelcomeMessages) ?? cachedChannel?.flags.contains(.hasWelcomeMessages) ?? false),
        "linkedAddress": linked?.addressName.map(Value.string) ?? .null, "linkedTitle": linked.map { .string($0.displayTitle) } ?? .null,
        "historyVisible": .bool(basic == nil && cachedChannel?.flags.contains(.preHistoryEnabled) == true),
        "stickerTitle": cachedChannel?.stickerPack.map { .string($0.title) } ?? .null,
        "adminCount": summary?.adminCount.map { .int(Int($0)) } ?? .null, "blockedCount": summary?.kickedCount.map { .int(Int($0)) } ?? .null,
        "displayTitle": .string(group.displayTitle),
        "inviteCount": .int(Int(inviteLinksCount)), "level": .int(Int(channel?.approximateBoostLevel ?? 0)),
        "editName": draft?.editingName.map(Value.string) ?? .null, "editDescription": draft.map { .string($0.editingDescriptionText) } ?? .null,
        "basic": .bool(basic != nil), "cached": .bool(basic != nil ? cachedGroup != nil : channel != nil && cachedChannel != nil),
        "editing": .bool(draft != nil), "creator": .bool(access.isCreator), "admin": .bool(basicAdmin != nil || channel?.adminRights != nil),
        "adminCanChangeInfo": .bool(basicAdmin?.rights.contains(.canChangeInfo) == true),
        "member": .bool(isMember), "changeInfo": .bool(access.canEditGroupInfo), "banMembers": .bool(access.canEditMembers),
        "public": .bool(access.isPublic), "invite": .bool(access.canCreateInviteLink), "permissions": permissions,
        "welcome": .bool(basic?.hasPermission(.manageWelcomeMessages) ?? channel?.hasPermission(.manageWelcomeMessages) ?? false),
        "stickerSet": .bool(cachedChannel?.flags.contains(.canSetStickerSet) == true),
        "forum": .bool(channel?.flags.contains(.isForum) == true), "discussion": .bool(hasDiscussion),
        "linkedDiscussion": .bool(linked != nil), "community": .bool(communityId != nil),
        "minimumTopics": configuredForumMinimum.map(Value.int) ?? .null, "basicMemberCount": .int(cachedGroup?.participants?.participants.count ?? 0),
        "memberCount": summary?.memberCount.map { .int(Int($0)) } ?? .null, "requests": .int(Int(joinRequestsCount)),
        "gigagroup": .bool(channel?.flags.contains(.isGigagroup) == true), "scam": .bool(group.isScam), "fake": .bool(group.isFake),
        "basicAbout": cachedGroup?.about.map(Value.string) ?? .null, "channelAbout": cachedChannel?.about.map(Value.string) ?? .null,
        "usernames": .bool(!usernames.isEmpty), "showId": .bool(FastSettings.canViewPeerId),
        "verified": .bool(group.isVerified || cachedChannel?.verification != nil),
        "stars": .bool(cachedChannel?.flags.contains(.canViewStarsRevenue) == true && stars != nil),
        "loaded": .bool(mediaTabsData.loaded && controller != nil), "collections": .int(mediaTabsData.collections.count)
    ], environment: PeerInfoPresentationLocalization.shared)
    return Entry.entries(plan) { key in
        switch key {
        case "gap": return .section
        case "media": return controller.map { .media(.init(controller: $0, isVisible: plan["media"] == .bool(true), tabs: mediaTabsData)) }
        case "header": return .info(editingState: draft != nil, updatingPhotoState: state.updatingPhotoState, mutedByDefault: mutedByDefault, view: .init(view: view, matchesSingleMissingPeer: true))
        case "aboutFooter": return .groupAboutDescription
        case "forumFooter": return .forumInfo
        case "verifiedInfo": return .verifiedInfo(value: cachedChannel?.verification)
        case "balance": return stars.map { .balance(stars: $0.fullyFormatted, canSeeStars: true) }
        case "leave": return .leave
        case "title", "description": return .input
        case "groupType": return .groupTypeSetup
        case "preHistory": return .preHistory
        case "color": return channel.map { .color(peer: PeerEquatable(peer: $0)) }
        case "reactions":
            let allowed = (cachedGroup?.reactionSettings.knownValue ?? cachedChannel?.reactionSettings.knownValue)?.allowedReactions
            return .reactions(text: peerInfoReactionTitle(allowed, availableReactions: availableReactions), allowedReactions: allowed)
        case "welcomeMessages": return .welcomeMessages
        case "inviteLinks": return .inviteLinks
        case "requests": return .requests
        case "permissions": return .permissions
        case "administrators": return .administrators
        case "linkedChannel": return .linkedChannel
        case "stickerSet": return .groupStickerset
        case "topics":
            switch plan["topics"]?.asString {
            case "discussion": return .toggleForum(limit: .discussion)
            case "participants": return plan["minimumTopics"]?.asInt.map { .toggleForum(limit: .participants($0)) }
            default: return .toggleForum(limit: nil)
            }
        case "members": return .members
        case "blocked": return .blocked
        case "recentActions": return .recentActions
        case "addToCommunity": return .addToCommunity
        case "community": return communityId.map { .community(communityId: $0) }
        case "removeFromCommunity": return communityId.map { .removeFromCommunity(communityId: $0) }
        case "scam": return .scam(title: L.peerInfo.scam, text: L.groupInfo.scamWarning)
        case "fake": return .scam(title: L.peerInfo.fake, text: L.groupInfo.fakeWarning)
        case "about": return plan["about"]?.asString.map { .about(text: $0) }
        case "usernames": return .addressName(name: usernames)
        case "peerId": return .peerId(value: "\(group.id.id._internalGetInt64Value())")
        default:
            assertionFailure("Unknown group profile row \(key)")
            return nil
        }
    }
}
