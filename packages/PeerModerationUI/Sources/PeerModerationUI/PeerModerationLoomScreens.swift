import AppAnalytics
import Foundation
import HiddenChats
import HostedRows
import InputDataUI
import LoomCore
import LoomTelegram
import LoomTelegramAPI
import ModerationRules
import SwiftSignalKit
import LoomUI
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramScreenBackend
import TelegramTheme
import TelegramUtils

public enum PeerModerationHooks {
    public static var makeTagPreviewItem: (CGFloat, any AccountContextProtocol, RenderedChannelParticipant, String, String, TelegramPresentationTheme, @escaping () -> NSRect) -> HostedRowItem = { width, _, _, _, _, _, _ in
        HostedRowItem(NSSize(width: width + 40, height: 0), stableId: UInt32.random(in: .min ... .max))
    }
}

public enum PeerModerationLoomScreens {
    public static func validateDemotableParticipant(context: any AccountContextProtocol, participant: RenderedChannelParticipant?) -> Signal<Bool, NoError> {
        if let participant, !moderationRole(participant.participant, accountPeerId: context.account.peerId).allowsModeration(accountIsCreator: false) {
            LoomAppUI.info(L.channel.blacklistDemoteAdminError, for: context.hostWindow)
            return .single(false)
        }
        return .single(true)
    }
}

final class PeerPermissionsPage: LoomBoundLibrary, LoomPageBackend {
    private weak var context: (any AccountContextProtocol)?
    private let peerId: EnginePeer.Id
    private let subscriptions = DisposableSet()
    private var upgradedPeerId: EnginePeer.Id?

    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context, let id = arguments.peer() else { return nil }
        self.context = context
        peerId = id
    }

    deinit { subscriptions.dispose() }
    func close() { subscriptions.dispose() }

    func observe(_ read: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        guard case let .moderation(key) = read.fields, context?.account === backend.engine.account, backend.peerId(key) == peerId else { return nil }
        typealias Item = TelegramEngine.EngineData.Item
        let data = backend.engine.data.subscribe(Item.Peer.Peer(id: peerId), Item.Peer.CachedData(id: peerId),
            Item.Configuration.Limits(), Item.Configuration.App()) |> map { peer, cached, limits, config in
            let paid = { (key: String, fallback: Int) in (config.data?[key] as? Double).flatMap(Int.init(exactly:)) ?? fallback }
            return LoomAppDataUpdate(Self.moderation(peer, cachedData: cached, maxMembers: Int(limits.maxSupergroupMemberCount),
                maxStars: paid("stars_paid_message_amount_max", 10000), commissionPermille: paid("stars_paid_message_commission_permille", 850)))
        } |> distinctUntilChanged(isEqual: { $0.value == $1.value })
        let work = (backend.visible(peerId, data) |> deliverOnMainQueue).start(next: emit)
        subscriptions.add(work)
        return { [subscriptions] in work.dispose(); subscriptions.remove(work) }
    }

    private static func moderation(_ peer: EnginePeer?, cachedData: EngineCachedPeerData?, maxMembers: Int, maxStars: Int, commissionPermille: Int) -> Value {
        let channel = peer?._asPeer() as? TelegramChannel, defaults: TelegramChatBannedRights?
        if let channel, cachedData is CachedChannelData { defaults = channel.defaultBannedRights } else if case let .legacyGroup(group)? = peer, cachedData is CachedGroupData {
            defaults = group.defaultBannedRights
        } else { defaults = nil }
        guard let peer, let defaults else { return .null }
        var fields: [String: Value] = ["kind": .string(channel != nil ? "channel" : "group"), "isForum": .bool(channel?.flags.contains(.isForum) == true),
            "isPublic": .bool(peer.addressName != nil), "defaultFlags": .integer(defaults.flags.rawValue),
            "maxStars": .int(maxStars), "commissionPermille": .int(commissionPermille)]
        if let channel, let cached = cachedData as? CachedChannelData {
            fields["gigagroup"] = .bool(channel.flags.contains(.isGigagroup))
            fields["isCreator"] = .bool(channel.flags.contains(.isCreator))
            fields["memberCount"] = .optionalInt(cached.participantsSummary.memberCount)
            fields["maxSupergroupMembers"] = .int(maxMembers)
            fields["paidMessagesAvailable"] = .bool(cached.flags.contains(.paidMessagesAvailable))
            fields["price"] = channel.sendPaidMessageStars.map { .integer($0.value) } ?? .null
            fields["slowMode"] = .int(Int(cached.slowModeTimeout ?? 0))
            fields["boosters"] = .optionalInt(cached.boostsToUnrestrict)
            fields["kickedCount"] = .optionalInt(cached.participantsSummary.kickedCount)
        }
        return .record(fields)
    }

    func write(_ write: LoomWriteRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        guard let context, context.account === backend.engine.account else { return false }
        let peers = backend.engine.peers
        let operation: (EnginePeer.Id) -> Signal<Void, ConvertGroupToSupergroupError>
        func confirm(_ key: String, _ request: @escaping (EnginePeer.Id) -> Signal<Never, NoError>, _ holds: @escaping (TelegramChannel?, EngineCachedPeerData?) -> Bool) {
            guard let id = backend.peerId(key), id == peerId || id == upgradedPeerId else { return call.fail("failed") }
            let signal = backend.engine.confirmed(request(id), in: id) { holds($0 as? TelegramChannel, $1) } |> castError(Void.self) |> mapToSignal { matches -> Signal<Void, Void> in matches ? .complete() : .fail(Void()) }
            backend.whenVisible(id, otherwise: { call.fail("failed") }) { backend.complete(call, signal) }
        }
        switch write.fields {
        case let .setBoostsToUnrestrict(key, boosts):
            let boosts = Int32(boosts ?? 0)
            confirm(key, { peers.updateChannelBoostsToUnlockRestrictions(peerId: $0, boosts: boosts) }) { _, cached in
                ((cached as? CachedChannelData)?.boostsToUnrestrict ?? 0) == boosts
            }
            return true
        case let .setPaidMessagePrice(key, price):
            let stars = price.map { StarsAmount(value: Int64($0), nanos: 0) }
            confirm(key, { peers.updateChannelPaidMessagesStars(peerId: $0, stars: stars, broadcastMessagesAllowed: false) }) { channel, _ in
                (channel?.sendPaidMessageStars?.value ?? 0) == stars?.value ?? 0
            }
            return true
        case let .setDefaultRights(key, mask):
            guard let id = backend.peerId(key), id == peerId || id == upgradedPeerId else { call.fail("failed"); return true }
            let signal = context.setDefaultRights(.init(flags: .init(rawValue: Int32(clamping: mask)), untilDate: .max), in: id)
            backend.whenVisible(id, otherwise: { call.fail("failed") }) { backend.complete(call, signal) }
            return true
        case let .setSlowMode(key, timeout) where backend.peerId(key) == peerId:
            operation = { peers.updateChannelSlowModeInteractively(peerId: $0, timeout: Int32(clamping: timeout)) |> mapError { _ in .generic } }
        case let .setMemberRights(key, user, flags, until) where backend.peerId(key) == peerId:
            guard let member = backend.peerId(user) else { call.fail("failed"); return true }
            let rights = TelegramChatBannedRights(flags: .init(rawValue: Int32(clamping: flags)), untilDate: Int32(clamping: until))
            operation = { [weak context] target in
                let signal = context?.peerChannelMemberCategoriesContextsManager.updateMemberBannedRights(peerId: target, memberId: member, bannedRights: rights)
                return (signal ?? .complete()) |> mapError { _ in .generic }
            }
        case .setSlowMode, .setMemberRights: call.fail("failed"); return true
        default: return false
        }
        let upgrade: Signal<EnginePeer.Id?, ConvertGroupToSupergroupError> = peerId.namespace == Namespaces.Peer.CloudGroup
            ? peers.convertGroupToSupergroup(peerId: peerId) |> mapToSignal { id in operation(id) |> mapToSignal { _ in .complete() } |> then(.single(Optional(id))) }
            : operation(peerId) |> map { _ in nil }
        let signal = write.operation == .setMemberRights ? pendingToast(upgrade, for: context.hostWindow) : upgrade
        call.waiveTimeout()
        backend.whenVisible(peerId, otherwise: { call.fail("failed") }) { [weak self, weak backend] in
            backend?.complete(call, signal, value: { [weak self] id in
                self?.upgradedPeerId = id
                return id.map { .peerKey($0) } ?? .null
            }, error: { $0 == .tooManyChannels ? "tooManyChannels" : "failed" })
        }
        return true
    }
}

final class PeerMembersSession: LoomBoundLibrary, LoomAppDataHost, LoomPageBackend {
    private let peerId: EnginePeer.Id
    private weak var account: Account?
    private var participants: [EnginePeer.Id: RenderedChannelParticipant] = [:]
    private var control: PeerChannelMemberCategoryControl?

    init?(_ arguments: LoomScreenArguments) {
        guard let peerId = arguments.peer() else { return nil }
        self.peerId = peerId
        account = arguments.context?.account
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
        let id = EnginePeer.Id(raw)
        let engine = context.engine, manager = context.peerChannelMemberCategoriesContextsManager
        let channelData = engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: id), TelegramEngine.EngineData.Item.Peer.CachedData(id: id), TelegramEngine.EngineData.Item.Configuration.App())
        let contactsPromise = Promise<[RenderedChannelParticipant]?>(nil), recentPromise = Promise<[RenderedChannelParticipant]?>(nil)
        let (contactsSub, _) = manager.contacts(peerId: id, updated: { contactsPromise.set(.single($0.list)) })
        let (recentSub, handle) = manager.recent(peerId: id, updated: { recentPromise.set(.single($0.list)) })
        control = handle
        let lists = combineLatest(contactsPromise.get(), recentPromise.get())
        let visibility = HiddenChatsContext.context(for: context.account).visibility
        let stream = combineLatest(queue: .mainQueue(), channelData, lists, visibility)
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
            let record = { (participant: RenderedChannelParticipant) in
                Self.memberRecord(participant, removable: Self.mayRemove(participant.participant, accountId: context.peerId, canBanMembers: channel.hasPermission(.banMembers), isCreator: channel.flags.contains(.isCreator)))
            }
            update(.record([
                "ready": true, "isChannel": .bool(isBroadcast), "canAdd": .bool(channel.hasPermission(.inviteMembers)),
                "canAddMembers": .bool(canAddMembers), "canBanMembers": .bool(channel.hasPermission(.banMembers)),
                "canAddAdmins": .bool(channel.hasPermission(.addAdmins)), "canManageRanks": .bool(channel.hasPermission(.manageRanks)),
                "canEditOwnRank": .bool(channel.hasPermission(.editRank)), "isCreator": .bool(channel.flags.contains(.isCreator)),
                "accountId": .string(String(context.peerId.toInt64())), "membersHidden": (cached?.membersHidden.knownValue?.value).map(Value.bool) ?? .null,
                "memberCount": (cached?.participantsSummary.memberCount).map { .int(Int($0)) } ?? .null,
                "hiddenMembersMinSize": .int(minSize), "timeDifference": .int(Int(context.timeDifference)),
                "contacts": .list(contacts.map(record)), "recent": .list(recent.map(record)),
            ]))
        })
        return { [weak self] in
            self?.control = nil
            contactsSub.dispose(); recentSub.dispose(); disposable.dispose()
        }
    }

    func perform(_ action: LoomActionRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        guard case let .setMembersHidden(key, hidden) = action.fields, backend.peerId(key) == peerId, account === backend.engine.account else { return false }
        let window = (call.ownerScreen?.account as? any AccountContextProtocol)?.hostWindow
        backend.whenVisible(peerId) { [engine = backend.engine, peerId] in
            let request = engine.confirmed(engine.peers.updateChannelMembersHidden(peerId: peerId, value: hidden), in: peerId) { _, cached in
                (cached as? CachedChannelData)?.membersHidden.knownValue?.value == hidden
            }
            _ = (request |> deliverOnMainQueue).startStandalone(next: { if !$0, let window { LoomAppUI.info(L.unscoped.unknownError, for: window) } })
        }
        return true
    }

    func perform(_ request: LoomActionRequest, call: LoomCall) {
        guard case let .moreChannelMembers(peer) = request.fields, let raw = Int64(peer), let control,
              let context = call.ownerScreen?.account as? any AccountContextProtocol else { return }
        context.peerChannelMemberCategoriesContextsManager.loadMore(peerId: EnginePeer.Id(raw), control: control)
    }

    private static func mayRemove(_ participant: ChannelParticipant, accountId: EnginePeer.Id, canBanMembers: Bool, isCreator: Bool) -> Bool {
        ModerationEligibility(isChannel: false, canBanMembers: canBanMembers, isSelf: participant.peerId == accountId, isUserOrBot: true)
            .mayRemove(moderationRole(participant, accountPeerId: accountId), accountIsCreator: isCreator)
    }

    private static func memberRecord(_ participant: RenderedChannelParticipant, removable: Bool) -> Value {
        let (role, invitedAt): (String, Int32?) = switch participant.participant {
        case .creator: ("owner", nil)
        case let .member(_, date, adminInfo, _, _, _): (adminInfo != nil ? "admin" : "member", date)
        }
        return .record([
            "id": .string(String(participant.peer.id.toInt64())),
            "title": .string(participant.peer._asPeer().displayTitle),
            "presence": UserPresenceFacts.record(participant.presences[participant.peer.id] as? TelegramUserPresence),
            "isBot": .bool((participant.peer._asPeer() as? TelegramUser)?.botInfo != nil),
            "role": .string(role),
            "rank": participant.participant.rank.map(Value.string) ?? .null,
            "removable": .bool(removable),
            "invitedAt": invitedAt.map { .int(Int($0)) } ?? .null,
        ])
    }

    private func handle(_ command: String, _ args: [Value], _ call: LoomCall, screen: LoomScreenController, context: any AccountContextProtocol) {
        let openInfo: (EnginePeer.Id) -> Void = { [weak screen] id in
            if let nav = screen?.navigationController { context.openProfile(id, in: nav) }
        }
        let openEditTag: (RenderedChannelParticipant) -> Void = { [peerId] participant in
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
            if let raw = args.first?.asString.flatMap(Int64.init), let participant = participants[EnginePeer.Id(raw)] { openEditTag(participant) }
        case "search":
            let manager = context.peerChannelMemberCategoriesContextsManager
            let data = screen.loomView?.value(of: "data")
            let participants = Atomic<[EnginePeer.Id: RenderedChannelParticipant]>(value: [:])
            let source: PeerPickerSource = .channelMembers(peerId: peerId, manager: manager, settings: [], participants: participants, contextMenu: { [self, weak screen] peer, closeSearch in
                guard let participant = participants.with({ $0[peer.id] }) else {
                    return .single([ContextMenuItem(L.chat.contextPeerOpenInfo, handler: { closeSearch(); openInfo(peer.id) }, itemImage: "menu_open_profile")])
                }
                return .single(memberMenuItems(participant, data: data, accountId: context.peerId, beforeAction: closeSearch, openEditTag: openEditTag, removeMember: { memberId in
                    screen?.handle("remove", [memberId.loomValue, .string(participant.peer._asPeer().displayTitle)])
                }, openInfo: openInfo))
            })
            let picker = LoomPeerPicker.present(window: context.window, context: context, title: L.selectPeers.titleSearchMembers, source: source, limit: 1, query: args.first?.text ?? "")
            _ = (picker |> deliverOnMainQueue).start(next: { if let id = $0.first { openInfo(id) } })
        default: break
        }
        call.reply(.null)
    }

    private func memberMenuItems(_ participant: RenderedChannelParticipant, data: Value?, accountId: EnginePeer.Id, beforeAction: @escaping () -> Void, openEditTag: @escaping (RenderedChannelParticipant) -> Void, removeMember: @escaping (EnginePeer.Id) -> Void, openInfo: @escaping (EnginePeer.Id) -> Void) -> [ContextMenuItem] {
        var items = [ContextMenuItem(L.chat.contextPeerOpenInfo, handler: { beforeAction(); openInfo(participant.peer.id) }, itemImage: "menu_open_profile")]
        guard case let .record(fields)? = data else { return items }
        if fields["isChannel"]?.isTruthy != true, fields["canManageRanks"]?.isTruthy == true || (participant.peer.id == accountId && fields["canEditOwnRank"]?.isTruthy == true) {
            items.insert(ContextMenuItem(L.channel.memberEditTag, handler: { beforeAction(); openEditTag(participant) }, itemImage: "menu_tag_rename"), at: 0)
        }
        if Self.mayRemove(participant.participant, accountId: accountId, canBanMembers: fields["canBanMembers"]?.isTruthy == true, isCreator: fields["isCreator"]?.isTruthy == true) {
            items.append(contentsOf: [ContextMenuItem.separator(), ContextMenuItem(L.confirm.delete, handler: { beforeAction(); removeMember(participant.peer.id) }, destructive: true, itemImage: "menu_delete")])
        }
        return items
    }
}

final class RestrictedMember: LoomBoundLibrary {
    private let peerId: EnginePeer.Id, memberId: EnginePeer.Id
    private let participant: ChannelParticipant?
    private let updated: ((TelegramChatBannedRights) -> Void)?
    private let origin: AnalyticsContext

    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context, let peerId = arguments.peer(), let memberId = arguments.peer("memberId") else { return nil }
        (self.peerId, self.memberId) = (peerId, memberId)
        participant = arguments.native("initialParticipant")
        updated = arguments.native("updated")
        origin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: arguments.native("analyticsContext") ?? Analytics.shared.unresolvedContext())
            .restricting(peerId: memberId)
            .restricting(peerId: participant?.peerId ?? memberId)
    }

    func bind(_ screen: inout LoomScreenConfiguration) {
        screen.state["reference"] = .int(Int(Date().timeIntervalSince1970))
        screen.libraries = LoomTelegramLibraries.requests { [weak self] _, _, call in self?.currentBan(call) }
        guard let participant else { return }
        if case .member = participant { screen.state["participant"] = "member" } else { screen.state["participant"] = "creator" }
        guard let ban = participant.banInfo else { return }
        screen.state.merge(["banFlags": .int(Int(ban.rights.flags.rawValue)), "banUntil": .int(Int(ban.rights.untilDate)),
                            "bannedBy": ban.restrictedBy.loomValue, "bannedAt": .int(Int(ban.timestamp))]) { $1 }
    }

    private func currentBan(_ call: LoomCall) {
        guard peerId.namespace == Namespaces.Peer.CloudChannel else { return call.reply(.record([:])) }
        guard let context = call.ownerScreen?.account as? any AccountContextProtocol else { return call.reply(.null) }
        let request = context.engine.peers.fetchChannelParticipant(peerId: peerId, participantId: memberId)
        let work = (pendingToast(request, for: context.hostWindow, cancellable: false) |> deliverOnMainQueue).start(next: { member in
            guard let member else { return call.reply(.null) }
            call.reply(.record(member.banInfo.map { ["flags": .int(Int($0.rights.flags.rawValue)), "until": .int(Int($0.rights.untilDate))] } ?? [:]))
        })
        call.onCancel { work.dispose() }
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
