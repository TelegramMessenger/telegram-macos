import AppAnalytics
import Foundation
import HiddenChats
import HostedRows
import InputDataUI
import LoomCore
import LoomTelegram
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import LoomUI
import TelegramContext
import TelegramCore
import TelegramScreenBackend
import TelegramTheme
import TelegramUtils

public enum PeerModerationTagRankType {
    case none
    case admin
    case owner
}

public enum PeerModerationHooks {
    public static var makeTagPreviewItem: (CGFloat, any AccountContextProtocol, Peer, String, PeerModerationTagRankType, String, TelegramPresentationTheme, @escaping () -> NSRect) -> HostedRowItem = { width, _, _, _, _, _, _, _ in
        HostedRowItem(NSSize(width: width + 40, height: 0), stableId: UInt32.random(in: .min ... .max))
    }
}

public enum PeerModerationLoomScreens {
    public static func validateDemotableParticipant(context: any AccountContextProtocol, participant: RenderedChannelParticipant?) -> Signal<Bool, NoError> {
        if let participant {
            let canDemote: Bool
            if case let .member(_, _, adminInfo, _, _, _) = participant.participant {
                canDemote = adminInfo.map { $0.canBeEditedByAccountPeer || $0.promotedBy == context.account.peerId } ?? true
            } else {
                canDemote = false
            }
            if !canDemote {
                LoomAppUI.info(L.channel.blacklistDemoteAdminError, for: context.hostWindow)
                return .single(false)
            }
        }
        return .single(true)
    }
}

final class PeerMembersSession: LoomBoundLibrary, LoomAppDataHost {
    private let peerId: PeerId
    private var participants: [PeerId: RenderedChannelParticipant] = [:]
    private var control: PeerChannelMemberCategoryControl?

    init?(_ arguments: LoomScreenArguments) {
        guard let peerId = arguments.peer() else { return nil }
        self.peerId = peerId
    }

    func bind(_ screen: inout LoomScreenConfiguration) {
        screen.libraries = LoomTelegramLibraries.requests { [weak self] command, args, call in
            guard let self, let screen = call.ownerScreen, let context = screen.account as? any AccountContextProtocol else { return call.reply(.null) }
            self.handle(command, args, call, screen: screen, context: context)
        }
    }

    func observe(_ request: LoomReadRequest, call: LoomCall, update: @escaping (Value) -> Void) -> () -> Void {
        guard case let .channelMembers(peer) = request.fields, let raw = Int64(peer),
              let context = call.ownerScreen?.account as? any AccountContextProtocol else { return {} }
        let id = PeerId(raw)
        let engine = context.engine, manager = context.peerChannelMemberCategoriesContextsManager
        let channelData = engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: id), TelegramEngine.EngineData.Item.Peer.CachedData(id: id), TelegramEngine.EngineData.Item.Configuration.App())
        let contactsPromise = Promise<[RenderedChannelParticipant]?>(nil), recentPromise = Promise<[RenderedChannelParticipant]?>(nil)
        let (contactsSub, _) = manager.contacts(peerId: id, updated: { contactsPromise.set(.single($0.list)) })
        let (recentSub, handle) = manager.recent(peerId: id, updated: { recentPromise.set(.single($0.list)) })
        control = handle
        let lists = combineLatest(contactsPromise.get(), recentPromise.get())
        let visibility = HiddenChatsContext.context(for: context.account).visibility
        let stream = combineLatest(channelData, lists, visibility) |> deliverOnMainQueue
        let disposable = stream.start(next: { [weak self, weak context] view, lists, visibility in
            guard let context else { return }
            func empty(ready: Bool) -> Value { ["ready": .bool(ready), "isChannel": true, "canAdd": false, "contacts": [], "recent": []] }
            guard visibility.isVisible(id) else { return update(empty(ready: true)) }
            guard let contactsRaw = lists.0, let recentRaw = lists.1 else { return update(empty(ready: false)) }
            for participant in contactsRaw + recentRaw { self?.participants[participant.peer.id] = participant }
            guard case let .channel(channel)? = view.0 else { return update(empty(ready: true)) }
            let contacts = contactsRaw.filter { visibility.isVisible($0.peer.id) }
            let recent = recentRaw.filter { visibility.isVisible($0.peer.id) }
            let cached = view.1 as? CachedChannelData
            let isBroadcast: Bool
            if case .broadcast = channel.info { isBroadcast = true } else { isBroadcast = false }
            let minSize = (view.2.data?["hidden_members_group_size_min"] as? String).flatMap(Int.init) ?? (view.2.data?["hidden_members_group_size_min"] as? Double).map(Int.init) ?? 1
            let canAddMembers = channel.hasPermission(.inviteMembers) || channel.flags.contains(.isCreator) || channel.adminRights?.rights.contains(.canInviteUsers) == true
            LoomPeerAvatars.source(call, account: context.account)?.update((contacts + recent).map { $0.peer._asPeer() })
            update(.record([
                "ready": true, "isChannel": .bool(isBroadcast), "canAdd": .bool(channel.hasPermission(.inviteMembers)),
                "canAddMembers": .bool(canAddMembers), "canBanMembers": .bool(channel.hasPermission(.banMembers)),
                "canAddAdmins": .bool(channel.hasPermission(.addAdmins)), "canManageRanks": .bool(channel.hasPermission(.manageRanks)),
                "canEditOwnRank": .bool(channel.hasPermission(.editRank)), "isCreator": .bool(channel.flags.contains(.isCreator)),
                "accountId": .string(String(context.peerId.toInt64())), "membersHidden": (cached?.membersHidden.knownValue?.value).map(Value.bool) ?? .null,
                "memberCount": (cached?.participantsSummary.memberCount).map { .int(Int($0)) } ?? .null,
                "hiddenMembersMinSize": .int(minSize), "timeDifference": .int(Int(context.timeDifference)),
                "contacts": .list(contacts.map(Self.memberRecord)), "recent": .list(recent.map(Self.memberRecord)),
            ]))
        })
        return { [weak self] in
            self?.control = nil
            contactsSub.dispose(); recentSub.dispose(); disposable.dispose()
        }
    }

    func perform(_ request: LoomActionRequest, call: LoomCall) {
        guard case let .moreChannelMembers(peer) = request.fields, let raw = Int64(peer), let control,
              let context = call.ownerScreen?.account as? any AccountContextProtocol else { return }
        context.peerChannelMemberCategoriesContextsManager.loadMore(peerId: PeerId(raw), control: control)
    }

    private static func memberRecord(_ participant: RenderedChannelParticipant) -> Value {
        let (role, promotedBy, invitedAt): (String, PeerId?, Int32?) = switch participant.participant {
        case .creator: ("owner", nil, nil)
        case let .member(_, date, adminInfo, _, _, _): (adminInfo != nil ? "admin" : "member", adminInfo?.promotedBy, date)
        }
        return .record([
            "id": .string(String(participant.peer.id.toInt64())),
            "title": .string(participant.peer._asPeer().displayTitle),
            "presence": UserPresenceFacts.record(participant.presences[participant.peer.id] as? TelegramUserPresence),
            "isBot": .bool((participant.peer._asPeer() as? TelegramUser)?.botInfo != nil),
            "role": .string(role),
            "rank": participant.participant.rank.map(Value.string) ?? .null,
            "promotedBy": promotedBy.map { .string(String($0.toInt64())) } ?? .null,
            "invitedAt": invitedAt.map { .int(Int($0)) } ?? .null,
        ])
    }

    private func handle(_ command: String, _ args: [Value], _ call: LoomCall, screen: LoomScreenController, context: any AccountContextProtocol) {
        let peerId = self.peerId
        let openInfo: (PeerId) -> Void = { [weak screen] id in
            if let nav = screen?.navigationController { context.openProfile(id, in: nav) }
        }
        let openEditTag: (RenderedChannelParticipant) -> Void = { participant in
            LoomScreens.present("channel.participant", context: context, native: ["peerId": peerId, "participant": participant])
        }
        switch command {
        case "pick":
            call.waiveTimeout()
            var picked = false
            let d = (LoomPeerPicker.present(window: context.window, context: context, title: L.channelMembers.selectTitle, source: .contacts(settings: [.contacts, .remote, .excludeBots])) |> take(1) |> deliverOnMainQueue).start(next: { ids in
                picked = true
                call.reply(.list(ids.map { .string(String($0.toInt64())) }))
            }, completed: { if !picked { call.reply(.null) } })
            call.onCancel { d.dispose() }
            return
        case "editTag":
            if let raw = args.first?.asString.flatMap(Int64.init), let participant = participants[PeerId(raw)] { openEditTag(participant) }
        case "search":
            let manager = context.peerChannelMemberCategoriesContextsManager
            let data = screen.loomView?.runtime.value(of: "data")
            let participants = Atomic<[PeerId: RenderedChannelParticipant]>(value: [:])
            let source: PeerPickerSource = .channelMembers(peerId: peerId, manager: manager, settings: [], participants: participants, contextMenu: { [self] peer, closeSearch in
                guard let participant = participants.with({ $0[peer.id] }) else {
                    return .single([ContextMenuItem(L.chat.contextPeerOpenInfo, handler: { closeSearch(); openInfo(peer.id) }, itemImage: "menu_open_profile")])
                }
                return .single(memberMenuItems(participant, data: data, accountId: context.peerId, beforeAction: closeSearch, openEditTag: openEditTag, removeMember: { memberId in
                    _ = manager.updateMemberBannedRights(peerId: peerId, memberId: memberId, bannedRights: TelegramChatBannedRights(flags: [.banReadMessages], untilDate: 0)).startStandalone()
                }, openInfo: openInfo))
            })
            _ = (LoomPeerPicker.present(window: context.window, context: context, title: L.selectPeers.titleSearchMembers, source: source, limit: 1) |> deliverOnMainQueue).start(next: { if let id = $0.first { openInfo(id) } })
        default: break
        }
        call.reply(.null)
    }

    private func memberMenuItems(_ participant: RenderedChannelParticipant, data: Value?, accountId: PeerId, beforeAction: @escaping () -> Void, openEditTag: @escaping (RenderedChannelParticipant) -> Void, removeMember: @escaping (PeerId) -> Void, openInfo: @escaping (PeerId) -> Void) -> [ContextMenuItem] {
        var items = [ContextMenuItem(L.chat.contextPeerOpenInfo, handler: { beforeAction(); openInfo(participant.peer.id) }, itemImage: "menu_open_profile")]
        guard case let .record(fields)? = data else { return items }
        if fields["isChannel"]?.isTruthy != true, fields["canManageRanks"]?.isTruthy == true || (participant.peer.id == accountId && fields["canEditOwnRank"]?.isTruthy == true) {
            items.insert(ContextMenuItem(L.channel.memberEditTag, handler: { beforeAction(); openEditTag(participant) }, itemImage: "menu_tag_rename"), at: 0)
        }
        if case let .member(id, _, adminInfo, _, _, _) = participant.participant, id != accountId,
           adminInfo.map({ fields["isCreator"]?.isTruthy == true || $0.promotedBy == accountId }) ?? (fields["canBanMembers"]?.isTruthy == true) {
            items.append(contentsOf: [ContextMenuItem.separator(), ContextMenuItem(L.confirm.delete, handler: { beforeAction(); removeMember(participant.peer.id) }, destructive: true, itemImage: "menu_delete")])
        }
        return items
    }
}

final class RestrictedMember: LoomBoundLibrary {
    private let participant: ChannelParticipant?
    private let updated: ((TelegramChatBannedRights) -> Void)?
    private let origin: AnalyticsContext

    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context, let peerId = arguments.peer(), let memberId = arguments.peer("memberId") else { return nil }
        participant = arguments.native("initialParticipant")
        updated = arguments.native("updated")
        origin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: arguments.native("analyticsContext") ?? Analytics.shared.unresolvedContext())
            .restricting(peerId: memberId)
            .restricting(peerId: participant?.peerId ?? memberId)
    }

    func bind(_ screen: inout LoomScreenConfiguration) {
        screen.state["reference"] = .int(Int(Date().timeIntervalSince1970))
        guard let participant else { return }
        if case .member = participant { screen.state["participant"] = "member" } else { screen.state["participant"] = "creator" }
        guard let ban = participant.banInfo else { return }
        screen.state.merge(["banFlags": .int(Int(ban.rights.flags.rawValue)), "banUntil": .int(Int(ban.rights.untilDate)),
                            "bannedBy": ban.restrictedBy.loomValue, "bannedAt": .int(Int(ban.timestamp))]) { $1 }
    }

    func attach(_ screen: LoomScreenController) {
        screen.analyticsContext = origin
        screen.hostModal?.analyticsContext = origin
    }

    func finish(_ result: Value) {
        guard case let .record(fields) = result, let flags = fields["flags"]?.asInt.flatMap(Int32.init(exactly:)),
              let until = fields["until"]?.asInt.flatMap(Int32.init(exactly:)) else { return }
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        updated?(TelegramChatBannedRights(flags: TelegramChatBannedRightsFlags(rawValue: flags), untilDate: until))
    }
}
