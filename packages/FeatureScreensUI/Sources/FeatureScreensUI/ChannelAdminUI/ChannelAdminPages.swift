import AppAnalytics
import HiddenChats
import InputDataUI
import LoomCore
import LoomTelegramAPI
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramScreenBackend

private func groupAdmins(_ view: EngineRawPeerView, accountPeerId: EnginePeer.Id) -> [RenderedChannelParticipant]? {
    guard let participants = (view.cachedData as? CachedGroupData)?.participants?.participants,
          let creator = participants.reversed().lazy.compactMap({ p -> EnginePeer? in if case .creator = p { return view.peers[p.peerId].map(EnginePeer.init) }; return nil }).first else { return nil }
    return participants.compactMap { participant in
        guard let peer = view.peers[participant.peerId] else { return nil }
        switch participant {
        case .creator: return RenderedChannelParticipant(participant: .creator(id: peer.id, adminInfo: nil, rank: nil), peer: .init(peer))
        case .admin:
            let info = ChannelParticipantAdminInfo(rights: TelegramChatAdminRights(rights: .internal_groupSpecific), promotedBy: creator.id, canBeEditedByAccountPeer: creator.id == accountPeerId)
            return RenderedChannelParticipant(participant: .member(id: peer.id, invitedAt: 0, adminInfo: info, banInfo: nil, rank: nil, subscriptionUntilDate: nil), peer: .init(peer), peers: [creator.id: creator, peer.id: .init(peer)])
        case .member: return nil
        }
    }
}

final class ChannelAdminsPage: LoomAppDataHost, LoomBoundLibrary {
    private let context: any AccountContextProtocol, peerId: EnginePeer.Id
    private weak var screen: LoomScreenController?
    private var avatars: (any LoomPeerAvatarSource)?, admins: [EnginePeer.Id: RenderedChannelParticipant] = [:]
    let removals = DisposableDict<EnginePeer.Id>()

    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context, let peerId = arguments.peer() else { return nil }
        (self.context, self.peerId) = (context, peerId)
    }

    func attach(_ screen: LoomScreenController) {
        self.screen = screen
        _ = screen.hostObject("channelAdmin") { self }
        avatars = LoomPeerAvatars.make(account: context.account, fallback: screen.images)
        screen.images = avatars
    }

    func observe(_: LoomReadRequest, call _: LoomCall, update: @escaping (Value) -> Void) -> () -> Void {
        let engine = context.engine, own = context.peerId, peerId = peerId
        let view = context.account.viewTracker.peerView(peerId)
        let list: Signal<[RenderedChannelParticipant]?, NoError> = peerId.namespace == Namespaces.Peer.CloudChannel
            ? context.peerChannelMemberCategoriesContextsManager.members(peerId, .admins, 5000) |> map { $0.loading && $0.participants.isEmpty ? nil : $0.participants }
            : view |> map { groupAdmins($0, accountPeerId: own) }
        let visible = HiddenChatsContext.context(for: context.account).visibility |> map { $0.isVisible(peerId) } |> distinctUntilChanged
        return combineLatest(queue: .mainQueue(), view, list, engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.App()), visible).start(next: { [weak self] view, list, config, visible in
            guard let self else { return }
            guard visible else { return update(.null) }
            if let id = (config.data?["telegram_antispam_user_id"] as? String).flatMap(Int64.init) {
                _ = (engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(id)))) |> mapToSignal { peer -> Signal<Never, NoError> in
                    guard peer == nil else { return .never() }
                    return engine.peers.updatedRemotePeer(peer: .user(id: id, accessHash: 0)) |> ignoreValues |> `catch` { _ in .never() }
                }).start()
            }
            let list = list ?? []
            admins = Dictionary(list.map { ($0.peer.id, $0) }, uniquingKeysWith: { first, _ in first })
            avatars?.update(list.map { $0.peer._asPeer() })
            update(record(view, list, antispamSize: (config.data?["telegram_antispam_group_size_min"] as? Double).map(Int.init) ?? 100))
        }).dispose
    }

    private func record(_ view: EngineRawPeerView, _ list: [RenderedChannelParticipant], antispamSize: Int) -> Value {
        let channel = view.peers[view.peerId] as? TelegramChannel, group = view.peers[view.peerId] as? TelegramGroup, cached = view.cachedData as? CachedChannelData
        let broadcast: TelegramChannelBroadcastInfo? = if case let .broadcast(info)? = channel?.info { info } else { nil }
        let isGroupCreator: Bool = if case .creator? = group?.role { true } else { false }
        let isChannel = channel != nil && cached != nil
        let rows: [Value] = list.map { row in
            let (isOwner, info, invitedAt): (Bool, ChannelParticipantAdminInfo?, Value) = switch row.participant {
            case .creator: (true, nil, .null)
            case let .member(_, date, info, _, _, _): (false, info, .int(Int(date)))
            }
            return ["id": .string(String(row.peer.id.toInt64())), "title": .string(row.peer._asPeer().displayTitle), "isOwner": .bool(isOwner), "invitedAt": invitedAt,
                    "promotedById": info.map { .string(String($0.promotedBy.toInt64())) } ?? .null, "promotedBy": info.flatMap { row.peers[$0.promotedBy] }.map { .string($0._asPeer().displayTitle) } ?? .null]
        }
        return ["kind": isChannel ? "channel" : group != nil ? "group" : .null, "broadcast": .bool(isChannel && broadcast != nil), "antispamMinSize": .int(antispamSize),
                "canDelete": .bool(isChannel && channel?.hasPermission(.deleteAllMessages) == true),
                "memberCount": isChannel ? cached?.participantsSummary.memberCount.map { .int(Int($0)) } ?? .null : .null, "antispamOn": .bool(isChannel && cached?.flags.contains(.antiSpamEnabled) == true),
                "canAdd": .bool(isChannel ? channel?.hasPermission(.addAdmins) == true : isGroupCreator), "canChangeInfo": .bool(isChannel && channel?.hasPermission(.changeInfo) == true),
                "creator": .bool(isChannel && channel?.flags.contains(.isCreator) == true), "signed": .bool(isChannel && broadcast?.flags.contains(.messagesShouldHaveSignatures) == true),
                "showProfile": .bool(isChannel && broadcast?.flags.contains(.messagesShouldHaveProfiles) == true), "accountId": .string(String(context.peerId.toInt64())),
                "admins": .list(isChannel || group != nil ? rows : [])]
    }

    func perform(_ request: LoomActionRequest, call: LoomCall) {
        let peers = context.engine.peers, peerId = peerId
        switch request.fields {
        case .channelAdminsSetSignatures(_, let sign, let show): _ = peers.toggleShouldChannelMessagesSignatures(peerId: peerId, signaturesEnabled: sign, profilesEnabled: show).startStandalone()
        case .channelAdminsEventLog:
            _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)) |> deliverOnMainQueue).startStandalone(next: { [context, weak screen] peer in
                guard let peer, let navigation = screen?.navigationController else { return }
                LoomScreens.open("channel.eventlog", context: context, native: ["peer": peer], presentation: .push, navigation: navigation)
            })
        case .channelAdminsOpen(_, let id): if let admin = Int64(id).flatMap({ admins[EnginePeer.Id($0)] }) { openEditor(admin.peer.id, admin.participant) }
        case .channelAdminsAdd:
            let found = Atomic<[EnginePeer.Id: RenderedChannelParticipant]>(value: [:])
            let source: PeerPickerSource = peerId.namespace == Namespaces.Peer.CloudGroup
                ? .groupMembers(peerId: peerId, participants: found)
                : .channelMembers(peerId: peerId, manager: context.peerChannelMemberCategoriesContextsManager, participants: found)
            _ = LoomPeerPicker.present(window: context.window, context: context, title: L.admins.addAdmin, source: source, limit: 1).start(next: { [weak self] ids in
                if let id = ids.first { self?.openEditor(id, found.with { $0[id]?.participant }) }
            })
        case .channelAdminsRemove(_, let event, let id):
            guard let admin = Int64(id).map(EnginePeer.Id.init) else { return }
            if peerId.namespace == Namespaces.Peer.CloudGroup { removals.set(context.sayIfRefused(peers.removeGroupAdmin(peerId: peerId, adminId: admin)), forKey: admin) } else {
                let request = context.peerChannelMemberCategoriesContextsManager.updateMemberAdminRights(peerId: peerId, memberId: admin, adminRights: nil, rank: nil, guardBotId: nil)
                removals.set((request |> deliverOnMainQueue).start(error: { if !event.isEmpty { call.send(event, [.string($0.code)]) } }), forKey: admin)
            }
        default: break
        }
    }

    private func openEditor(_ adminId: EnginePeer.Id, _ participant: ChannelParticipant?) {
        let upgraded: (EnginePeer.Id, @escaping () -> Void) -> Void = { [context, weak screen] upgraded, completion in
            guard let navigation = screen?.navigationController,
                  let chat = LoomScreens.controller("chat.screen", context: context, state: ["peerId": .int(Int(upgraded.toInt64()))]) as? LoomScreenController,
                  let admins = LoomScreens.controller("channel.admins", context: context, native: ["peerId": upgraded]) as? LoomScreenHost else { return }
            for page in [chat, admins] { page.navigationController = navigation; page.loadViewIfNeeded(navigation.bounds) }
            _ = (combineLatest(queue: .mainQueue(), chat.ready.get(), admins.ready.get()) |> filter { $0 && $1 } |> take(1)).start(next: { [weak navigation] _ in
                guard let navigation else { return }
                navigation.removeUntil(type(of: navigation.empty))
                for page in [chat, admins] { navigation.stackInsert(page, at: navigation.stack.count) }
                navigation.to(index: navigation.stack.count - 1)
                completion()
            })
        }
        var native: [String: Any] = ["peerId": peerId, "adminId": adminId, "upgradedToSupergroup": upgraded]
        if let participant { native["initialParticipant"] = participant }
        LoomScreens.present("channel.admin", context: context, native: native)
    }
}

func mergedAdminRights(_ current: ChannelParticipantAdminInfo?, edited: TelegramChatAdminRightsFlags, chosen: TelegramChatAdminRightsFlags) -> TelegramChatAdminRights? {
    let merged = (current?.rights.rights ?? []).subtracting(edited).union(chosen.intersection(edited))
    return merged.isEmpty && current == nil ? nil : TelegramChatAdminRights(rights: merged)
}

final class ChannelAdminPage: LoomAppDataHost, LoomBoundLibrary {
    private let context: any AccountContextProtocol, peerId: EnginePeer.Id, adminId: EnginePeer.Id, participant: ChannelParticipant?, origin: AnalyticsContext
    private let updated: (TelegramChatAdminRights?) -> Void, upgraded: (EnginePeer.Id, @escaping () -> Void) -> Void
    private let edit = MetaDisposable()

    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context, let peerId = arguments.peer(), let adminId = arguments.peer("adminId") else { return nil }
        (self.context, self.peerId, self.adminId, participant) = (context, peerId, adminId, arguments.native("initialParticipant"))
        origin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: arguments.native("analyticsContext") ?? Analytics.shared.unresolvedContext()).restricting(peerId: adminId).restricting(peerId: participant?.peerId ?? adminId)
        updated = arguments.native("updated") ?? { _ in }
        upgraded = arguments.native("upgradedToSupergroup") ?? { _, _ in }
    }

    func bind(_ screen: inout LoomScreenConfiguration) {
        let fields: [String: Value] = switch participant {
        case let .creator(_, info, _):
            ["kind": "creator", "admin": .bool(info != nil), "rights": AdminRight.value(of: info?.rights.rights), "editable": false]
        case let .member(_, _, adminInfo, _, _, _):
            ["kind": "member", "admin": .bool(adminInfo != nil), "rights": AdminRight.value(of: adminInfo?.rights.rights), "editable": .bool(adminInfo.map { $0.canBeEditedByAccountPeer || $0.promotedBy == context.peerId } ?? false)]
        case nil: ["kind": "none", "admin": false, "rights": .null, "editable": false]
        }
        let rank: Value = participant?.rank.map(Value.string) ?? .null
        screen.state.merge(["participant": .record(fields), "rank": rank, "initialRank": rank, "rankText": .string(participant?.rank ?? "")]) { $1 }
    }

    func attach(_ screen: LoomScreenController) {
        origin.apply(to: screen)
        _ = screen.hostObject("channelAdmin") { self }
    }

    private func showUpgraded(_ peerId: EnginePeer.Id, _ completion: @escaping () -> Void) {
        let target = origin.restricting(peerId: peerId)
        target.withPresentation { upgraded(peerId) { target.withPresentation(completion) } }
    }

    func perform(_ request: LoomActionRequest, call: LoomCall) {
        let peers = context.engine.peers, manager = context.peerChannelMemberCategoriesContextsManager, adminId = adminId
        func chat(_ id: String) -> EnginePeer.Id { Int64(id).map(EnginePeer.Id.init) ?? peerId }
        func finish(_ event: String, _ code: String = "") { if !event.isEmpty { call.send(event, [.string(code)]) } }
        func rights(_ names: [Value]) -> TelegramChatAdminRights { TelegramChatAdminRights(rights: AdminRight.flags(named: names.map(\.text))) }
        func changed(_ rights: TelegramChatAdminRights?) { origin.withPresentation { updated(rights) } }
        switch request.fields {
        case .channelAdminUpdate(let id, _, let event, let names, let rank, let guardBot):
            func save(_ value: TelegramChatAdminRights?, _ rank: String?) -> Signal<TelegramChatAdminRights?, String> {
                manager.updateMemberAdminRights(peerId: chat(id), memberId: adminId, adminRights: value, rank: rank, guardBotId: guardBot ? adminId : nil) |> mapError(\.code) |> map { _ in value }
            }
            var request = save(names.map(rights), rank)
            if let names, let participant, let seen = participant.adminInfo?.rights.rights {
                request = peers.fetchChannelParticipant(peerId: chat(id), participantId: adminId) |> castError(String.self) |> mapToSignal { current in
                    guard let current else { return .fail("notMember") }
                    let chosen = rights(names).rights, edited = chosen.symmetricDifference(seen).intersection(AdminRight.allFlags)
                    return save(mergedAdminRights(current.adminInfo, edited: edited, chosen: chosen), rank == participant.rank ? current.rank : rank)
                }
            }
            edit.set((request |> deliverOnMainQueue).start(next: changed, error: { finish(event, $0) }, completed: { finish(event) }))
        case .channelAdminAddMember(let id, _, let event):
            edit.set((manager.addMembers(peerId: chat(id), memberIds: [adminId]) |> deliverOnMainQueue).start(next: { _ in finish(event) }, error: { [weak self] error in
                self?.context.openPrivacyLimited(chat(id), [(adminId, error)])
                finish(event, "failed")
            }))
        case .channelAdminJoinRequests(let id, _, let event, let on):
            _ = (peers.toggleChannelJoinRequest(peerId: chat(id), enabled: true, guardBotId: on ? adminId : nil, clearGuardBot: !on) |> deliverOnMainQueue).start(error: { _ in finish(event, "failed") }, completed: { finish(event) })
        case .channelAdminAddGroupAdmin(let id, _, let event):
            edit.set((peers.addGroupAdmin(peerId: chat(id), adminId: adminId) |> deliverOnMainQueue).start(error: { finish(event, $0.code) }, completed: { finish(event) }))
        case .channelAdminRemoveGroupAdmin(let id, _, let event):
            edit.set((peers.removeGroupAdmin(peerId: chat(id), adminId: adminId) |> deliverOnMainQueue).start(error: { _ in finish(event, "failed") }, completed: { changed(nil); finish(event) }))
        case .channelAdminUpgrade(let id, _, let event, let names, let rank, let guardBot):
            let value = rights(names ?? [])
            edit.set((peers.convertGroupToSupergroup(peerId: chat(id)) |> mapError(\.code) |> mapToSignal { upgraded in
                manager.updateMemberAdminRights(peerId: upgraded, memberId: adminId, adminRights: value, rank: rank, guardBotId: guardBot ? adminId : nil) |> mapError(\.code) |> map { _ in upgraded }
            } |> mapToSignal { upgraded in
                manager.members(upgraded, .admins, 100) |> filter { !$0.loading } |> take(1) |> map { _ in upgraded } |> castError(String.self)
            } |> deliverOnMainQueue).start(next: { [weak self] upgraded in
                self?.showUpgraded(upgraded) {}
                finish(event)
            }, error: { finish(event, $0) }))
        case .channelAdminUpgradeForTransfer(let id, let event):
            edit.set((peers.convertGroupToSupergroup(peerId: chat(id)) |> deliverOnMainQueue).start(next: { [weak self] upgraded in
                self?.showUpgraded(upgraded) { if !event.isEmpty { call.send(event, ["", .string(String(upgraded.toInt64()))]) } }
            }, error: { if !event.isEmpty { call.send(event, [.string($0.code), .null]) } }))
        case .channelAdminTwoStep:
            let navigation = context.bindings.rootNavigation()
            let reset: () -> Void = { [weak navigation] in navigation?.removeUntil(LoomScreenHost.self) }
            reset()
            LoomScreens.open("settings.twostep", context: context, presentation: .push, navigation: navigation, onResult: { if $0.asString == "resetStack" { reset() } })
        default: break
        }
    }
}

final class BotAdminPage: LoomBoundLibrary, LoomPageBackend {
    private let context: any AccountContextProtocol

    init?(_ arguments: LoomScreenArguments) { if let context = arguments.context { self.context = context } else { return nil } }
    func attach(_ screen: LoomScreenController) { _ = screen.hostObject("page") { self } }

    func write(_ write: LoomWriteRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        guard case let .addBotAdmin(inputId, inputBot, isAdmin, inputRights, rank) = write.fields else { return false }
        guard let chatId = backend.peerId(inputId), let botId = backend.peerId(inputBot) else { call.fail(["ok": false, "memberError": "generic"]); return true }
        let peers = backend.engine.peers, manager = context.peerChannelMemberCategoriesContextsManager, flags = AdminRight.flags(named: inputRights.map(\.text))
        enum AddError: Error { case member(AddChannelMemberError), convert(ConvertGroupToSupergroupError), rights(UpdateChannelAdminRightsError, EnginePeer.Id?) }
        let request: Signal<EnginePeer.Id, AddError>
        if isAdmin {
            let promote: (EnginePeer.Id, EnginePeer.Id?) -> Signal<EnginePeer.Id, AddError> = { target, upgraded in
                manager.updateMemberAdminRights(peerId: target, memberId: botId, adminRights: .init(rights: flags), rank: rank, guardBotId: nil) |> map { _ in target } |> mapError { AddError.rights($0, upgraded) }
            }
            if chatId.namespace == Namespaces.Peer.CloudGroup {
                request = peers.convertGroupToSupergroup(peerId: chatId) |> mapError(AddError.convert) |> deliverOnMainQueue
                    |> mapToSignal { upgraded in promote(upgraded, upgraded) }
            } else {
                request = promote(chatId, nil)
            }
        } else if chatId.namespace == Namespaces.Peer.CloudGroup {
            request = peers.addGroupMember(peerId: chatId, memberId: botId) |> mapError { AddError.member($0.channelError) } |> map { chatId }
        } else {
            request = manager.addMembers(peerId: chatId, memberIds: [botId]) |> map { _ in chatId } |> mapError(AddError.member)
        }
        call.waiveTimeout()
        call.onCancel((request |> deliverOnMainQueue).start(next: { id in
            call.reply(["ok": true, "peerId": .string(String(id.toInt64()))])
        }, error: { error in
            switch error {
            case .convert(.tooManyChannels): call.fail(["ok": false, "inactive": true])
            case let .rights(error, upgraded):
                var fields: [String: Value] = ["ok": false, "rightsError": .string(error.code)]
                if let upgraded { fields["peerId"] = .string(String(upgraded.toInt64())) }
                call.fail(.record(fields))
            case let .member(error): call.fail(["ok": false, "memberError": .string(error.code)])
            case .convert(.generic): call.fail(["ok": false, "memberError": "generic"])
            }
        }).dispose)
        return true
    }
}
