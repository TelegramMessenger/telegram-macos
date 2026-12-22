import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

extension LoomAppDataAccountHooks {
    public typealias EventLogHost = (
        peerId: (LoomCall) -> PeerId?,
        bind: (LoomCall, @escaping () -> Void, @escaping (String) -> Void) -> () -> Void,
        push: (LoomCall, [ChannelAdminEventLogEntry], Bool, Bool, Bool) -> Void,
        setQuery: (LoomCall, String) -> Void,
        latest: (LoomCall) -> Void,
        reveal: (LoomCall, [String], [String]) -> Void,
        openFilters: (LoomCall, [RenderedChannelParticipant], Value) -> Void,
        openPeer: (LoomCall, PeerId) -> Void,
        focusMessage: (LoomCall, Int) -> Void,
        playAudio: (LoomCall) -> Void,
        restoreAudio: (LoomCall) -> Void
    )
    public typealias ChannelAdminHost = (
        openEventLog: (EnginePeer, LoomCall) -> Void,
        openAdmin: (PeerId, PeerId, ChannelParticipant?, LoomCall) -> Void,
        pickCandidate: (PeerId, LoomCall, @escaping (PeerId, ChannelParticipant?) -> Void) -> Void,
        openPrivacyLimited: (PeerId, PeerId, TelegramForbiddenInvitePeer?) -> Void,
        openTwoStep: () -> Void,
        notifyUpdated: (TelegramChatAdminRights?, LoomCall) -> Void,
        notifyUpgraded: (PeerId, LoomCall, @escaping () -> Void) -> Void,
        eventLog: EventLogHost
    )
}

func loomPeerDisplayName(_ peer: Peer) -> String {
    switch peer {
    case let user as TelegramUser:
        let full = [user.firstName, user.lastName].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
        return full.isEmpty ? (user.phone ?? "") : full
    case let channel as TelegramChannel: return channel.title
    case let group as TelegramGroup: return group.title
    case let community as TelegramCommunity: return community.title
    default: return ""
    }
}

final class LoomAppDataChannelAdminStore {
    var participants: [PeerId: [PeerId: RenderedChannelParticipant]] = [:]
    var eventLogs: [ObjectIdentifier: ChannelAdminEventLogContext] = [:]
    let requests = DisposableDict<String>()
    deinit { requests.dispose() }

    func setRemoval(_ disposable: Disposable, peerId: PeerId, adminId: PeerId) {
        requests.set(disposable, forKey: "remove:\(peerId.toInt64()):\(adminId.toInt64())")
    }
}

struct RecentActionsFilter {
    private static let flags: [String: AdminLogEventsFlags] = [
        "newMembers": [.join, .invite, .unban], "newAdmins": [.promote, .demote, .ranks], "leavingMembers": [.leave, .kick],
        "restrictions": [.unban, .ban, .unkick], "groupInfo": [.info, .settings, .forums], "pinnedMessages": .pinnedMessages,
        "editedMessages": .editMessages, "deletedMessages": .deleteMessages, "voiceChats": .calls, "invites": .invites,
    ]
    let selectedFlags: AdminLogEventsFlags, selectedAdmins: [PeerId]?
    init(_ selection: Value) {
        guard case let .record(record) = selection else {
            selectedFlags = .flags
            selectedAdmins = nil
            return
        }
        let events = record["full"]?.isTruthy == true ? nil : record["selectedEvents"]?.asList
        selectedFlags = events?.reduce(AdminLogEventsFlags()) { $0.union(Self.flags[$1.text] ?? []) } ?? .flags
        selectedAdmins = record["selectedAdmins"]?.asList?.compactMap { Int64($0.text).map(PeerId.init) }
    }
}

extension LoomAppDataAccountBackend {
    static let channelAdminRightOrder: [(String, TelegramChatAdminRightsFlags)] = [
        ("changeInfo", .canChangeInfo), ("postMessages", .canPostMessages), ("editMessages", .canEditMessages),
        ("deleteMessages", .canDeleteMessages), ("banUsers", .canBanUsers), ("inviteUsers", .canInviteUsers),
        ("pinMessages", .canPinMessages), ("addAdmins", .canAddAdmins), ("anonymous", .canBeAnonymous),
        ("manageCalls", .canManageCalls), ("manageTopics", .canManageTopics), ("postStories", .canPostStories),
        ("editStories", .canEditStories), ("deleteStories", .canDeleteStories), ("manageDirect", .canManageDirect),
        ("manageRanks", .canManageRanks), ("manageLinkedPeers", .canManageLinkedPeers), ("manageWelcomeMessages", .canManageWelcomeMessages),
    ]

    static func channelAdminRightNames(_ flags: TelegramChatAdminRightsFlags?) -> Value {
        flags.map { f in .list(channelAdminRightOrder.compactMap { f.contains($0.1) ? .string($0.0) : nil }) } ?? .null
    }

    static func ownershipTransferErrorCode(_ error: ChatOwnershipTransferError) -> String {
        switch error {
        case .generic: "generic"
        case .tooMuchJoined: "tooMuchJoined"
        case .authSessionTooFresh: "authSessionTooFresh"
        case .twoStepAuthMissing: "twoStepAuthMissing"
        case .twoStepAuthTooFresh: "twoStepAuthTooFresh"
        case .invalidPassword: "invalidPassword"
        case .requestPassword: "requestPassword"
        case .restricted: "restricted"
        case .userBlocked: "userBlocked"
        case .adminsTooMuch: "adminsTooMuch"
        case .userPublicChannelsTooMuch: "userPublicChannelsTooMuch"
        case .limitExceeded: "limitExceeded"
        case .userLocatedGroupsTooMuch: "userLocatedGroupsTooMuch"
        }
    }

    private static func convertErrorCode(_ error: ConvertGroupToSupergroupError) -> String {
        switch error {
        case .tooManyChannels: "convert.tooManyChannels"
        case .generic: "convert.generic"
        }
    }

    private static func groupAdminParticipants(_ view: PeerView, accountPeerId: PeerId) -> [RenderedChannelParticipant]? {
        guard let participants = (view.cachedData as? CachedGroupData)?.participants?.participants,
              let creator = participants.compactMap({ p -> Peer? in if case .creator = p { return view.peers[p.peerId] }; return nil }).last else { return nil }
        return participants.compactMap { participant in
            guard let peer = view.peers[participant.peerId] else { return nil }
            switch participant {
            case .creator: return RenderedChannelParticipant(participant: .creator(id: peer.id, adminInfo: nil, rank: nil), peer: .init(peer))
            case .admin:
                let info = ChannelParticipantAdminInfo(rights: TelegramChatAdminRights(rights: .internal_groupSpecific), promotedBy: creator.id, canBeEditedByAccountPeer: creator.id == accountPeerId)
                return RenderedChannelParticipant(participant: .member(id: peer.id, invitedAt: 0, adminInfo: info, banInfo: nil, rank: nil, subscriptionUntilDate: nil), peer: .init(peer), peers: [creator.id: .init(creator), peer.id: .init(peer)])
            case .member: return nil
            }
        }
    }

    func channelAdmins(_ peerId: PeerId) -> AppDataSignal {
        let accountPeerId = engine.account.peerId, engine = engine, store = channelAdminStore
        let view = engine.loomReadPeerView(peerId)
        let config = engine.data.subscribe(EngineItem.Configuration.App())
        let admins: Signal<[RenderedChannelParticipant]?, NoError>
        if peerId.namespace == Namespaces.Peer.CloudChannel, let members = hooks.members {
            admins = members(peerId, .admins, 5000) |> map { page in page.loading && page.participants.isEmpty ? nil : page.participants }
        } else {
            admins = view |> map { Self.groupAdminParticipants($0, accountPeerId: accountPeerId) }
        }
        return combineLatest(view, admins, config) |> deliverOnMainQueue |> map { view, list, config in
            if let rawId = config.data?["telegram_antispam_user_id"] as? String, let intId = Int64(rawId) {
                let botId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(intId))
                _ = (engine.data.get(EngineItem.Peer.Peer(id: botId)) |> mapToSignal { peer -> Signal<Never, NoError> in
                    guard peer == nil else { return .never() }
                    return engine.peers.updatedRemotePeer(peer: .user(id: botId.id._internalGetInt64Value(), accessHash: 0)) |> ignoreValues |> `catch` { _ in .never() }
                }).start()
            }
            let minSize = (config.data?["telegram_antispam_group_size_min"] as? Double).map(Int.init) ?? 100
            let map = Dictionary((list ?? []).map { ($0.peer.id, $0) }, uniquingKeysWith: { lhs, _ in lhs })
            store.participants[peerId] = map
            let rows: [Value] = (list ?? []).map { p in
                let (isOwner, info, invitedAt): (Bool, ChannelParticipantAdminInfo?, Value) = switch p.participant {
                case .creator: (true, nil, .null)
                case let .member(_, date, adminInfo, _, _, _): (false, adminInfo, .int(Int(date)))
                }
                return .record([
                    "id": .peerKey(p.peer.id), "title": .string(loomPeerDisplayName(p.peer._asPeer())), "isOwner": .bool(isOwner),
                    "invitedAt": invitedAt, "promotedById": info.map { .peerKey($0.promotedBy) } ?? .null,
                    "promotedBy": info.flatMap { p.peers[$0.promotedBy].map { loomPeerDisplayName($0._asPeer()) } }.map(Value.string) ?? .null,
                ])
            }
            var fields: LoomRecord = [
                "kind": .null, "broadcast": false, "forum": false, "memberCount": .null, "antispamOn": false, "canAdd": false, "canChangeInfo": false,
                "creator": false, "signed": false, "showProfile": false, "accountId": .peerKey(accountPeerId), "admins": .list(rows),
                "antispamMinSize": .int(minSize),
            ]
            if let peer = view.peers[view.peerId] as? TelegramChannel, let cached = view.cachedData as? CachedChannelData {
                let broadcast: TelegramChannelBroadcastInfo? = if case let .broadcast(info) = peer.info { info } else { nil }
                fields["kind"] = "channel"; fields["broadcast"] = .bool(broadcast != nil)
                fields["forum"] = .bool(peer.flags.contains(.isForum) && !peer.flags.contains(.isMonoforum))
                fields["memberCount"] = .optionalInt(cached.participantsSummary.memberCount)
                fields["antispamOn"] = .bool(cached.flags.contains(.antiSpamEnabled))
                fields["canAdd"] = .bool(peer.hasPermission(.addAdmins)); fields["canChangeInfo"] = .bool(peer.hasPermission(.changeInfo))
                fields["creator"] = .bool(peer.flags.contains(.isCreator))
                fields["signed"] = .bool(broadcast?.flags.contains(.messagesShouldHaveSignatures) == true)
                fields["showProfile"] = .bool(broadcast?.flags.contains(.messagesShouldHaveProfiles) == true)
            } else if let peer = view.peers[view.peerId] as? TelegramGroup {
                let isCreator: Bool = if case .creator = peer.role { true } else { false }
                fields["kind"] = "group"; fields["canAdd"] = .bool(isCreator)
            } else { fields["admins"] = .list([]) }
            return LoomAppDataUpdate(.record(fields), native: (list ?? []).map { $0.peer._asPeer() })
        }
    }

    func channelAdminInfo(_ peerId: PeerId, adminId: PeerId) -> AppDataSignal {
        let accountPeerId = engine.account.peerId
        let cached = engine.data.get(EngineItem.Peer.CachedData(id: peerId))
        let peers = engine.data.subscribe(EngineItem.Peer.Peer(id: peerId), EngineItem.Peer.Peer(id: adminId))
        return combineLatest(cached, peers) |> deliverOnMainQueue |> map { cached, peers in
            let chat = peers.0?._asPeer(), admin = peers.1?._asPeer(), guardBot = (cached as? CachedChannelData)?.guardBotId == adminId
            var kind = "", creator = false, canAddAdmins = false, inviteRestricted = false
            var mine: Value = .null, mask: TelegramChatAdminRightsFlags = [], baseMask: TelegramChatAdminRightsFlags = []
            if let channel = chat as? TelegramChannel {
                switch channel.info {
                case .broadcast: kind = "broadcast"; baseMask = .internal_broadcastSpecific
                case .group: kind = channel.flags.contains(.isForum) ? "forum" : "supergroup"; baseMask = .internal_groupSpecific
                }
                creator = channel.flags.contains(.isCreator)
                canAddAdmins = channel.hasPermission(.addAdmins)
                mine = Self.channelAdminRightNames(channel.adminRights?.rights)
                mask = .peerSpecific(peer: .channel(channel))
                inviteRestricted = channel.defaultBannedRights?.flags.contains(.banAddMembers) ?? false
            } else if let group = chat as? TelegramGroup {
                kind = "group"
                if case .creator = group.role { creator = true }
                mask = .internal_groupSpecific; baseMask = .internal_groupSpecific
                inviteRestricted = group.defaultBannedRights?.flags.contains(.banAddMembers) ?? false
            }
            let user = admin as? TelegramUser
            let isDeleted = user.map { $0.firstName == nil && $0.lastName == nil } ?? false
            let value: Value = .record([
                "ready": true, "kind": .string(kind), "creator": .bool(creator), "canAddAdmins": .bool(canAddAdmins),
                "mine": mine, "mask": Self.channelAdminRightNames(mask), "baseMask": Self.channelAdminRightNames(baseMask),
                "groupMask": Self.channelAdminRightNames(.internal_groupSpecific), "inviteRestricted": .bool(inviteRestricted),
                "title": .string(chat.map(loomPeerDisplayName) ?? ""), "guardBot": .bool(guardBot),
                "admin": .record([
                    "id": admin.map { .peerKey($0.id) } ?? "", "title": .string(admin.map(loomPeerDisplayName) ?? ""),
                    "bot": .bool(user?.botInfo != nil), "guardBot": .bool(user?.botInfo?.flags.contains(.isGuardBot) == true),
                    "deleted": .bool(isDeleted), "me": .bool(admin?.id == accountPeerId),
                ]),
            ])
            return LoomAppDataUpdate(value, native: admin.map { [$0] })
        }
    }

    func performChannelAdminAction(_ requestAction: LoomActionRequest, _ call: LoomCall) {
        func send(_ event: String, _ code: String) { if !event.isEmpty { call.send(event, [.string(code)]) } }
        let host = hooks.channelAdminHost(), store = channelAdminStore
        switch requestAction.fields {
        case .channelAdminsSetSignatures(let inputPeerId, let inputSign, let inputShow):
            guard let id = LoomAppDataRecords.peerId(inputPeerId) else { return }
            _ = engine.peers.toggleShouldChannelMessagesSignatures(peerId: id, signaturesEnabled: inputSign, profilesEnabled: inputShow).startStandalone()
        case .channelAdminsEventLog(let inputPeerId):
            guard let id = LoomAppDataRecords.peerId(inputPeerId) else { return }
            _ = (engine.data.get(EngineItem.Peer.Peer(id: id)) |> deliverOnMainQueue).startStandalone(next: { if let peer = $0 { host?.openEventLog(peer, call) } })
        case .channelAdminsOpen(let inputPeerId, let inputId):
            guard let id = LoomAppDataRecords.peerId(inputPeerId), let adminId = LoomAppDataRecords.peerId(inputId),
                  let p = store.participants[id]?[adminId] else { return }
            host?.openAdmin(id, adminId, p.participant, call)
        case .channelAdminsAdd(let inputPeerId):
            guard let id = LoomAppDataRecords.peerId(inputPeerId) else { return }
            host?.pickCandidate(id, call) { adminId, participant in
                host?.openAdmin(id, adminId, participant, call)
            }
        case .channelAdminsRemove(let inputPeerId, let event, let inputId):
            guard let id = LoomAppDataRecords.peerId(inputPeerId), let adminId = LoomAppDataRecords.peerId(inputId) else { return }
            if id.namespace == Namespaces.Peer.CloudGroup {
                store.setRemoval(engine.peers.removeGroupAdmin(peerId: id, adminId: adminId).start(), peerId: id, adminId: adminId)
            } else {
                let request = hooks.context?.peerChannelMemberCategoriesContextsManager.updateMemberAdminRights(peerId: id, memberId: adminId, adminRights: nil, rank: nil) ?? .fail(.generic)
                store.setRemoval((request |> deliverOnMainQueue).start(error: { send(event, Self.detailedAdminError($0)) }), peerId: id, adminId: adminId)
            }
        case .channelAdminUpdate(let inputPeerId, let inputAdminId, let inputEvent, let inputRights, let inputRank, let inputGuardBot):
            guard let id = LoomAppDataRecords.peerId(inputPeerId), let adminId = LoomAppDataRecords.peerId(inputAdminId) else { return }
            let event = inputEvent, rights: TelegramChatAdminRights? = (inputRights.map(Value.list) ?? .null) == .null ? nil : TelegramChatAdminRights(rights: Self.adminRightFlags((inputRights.map(Value.list) ?? .null)))
            let rank = inputRank, guardBotId: PeerId? = inputGuardBot ? adminId : nil
            let request = hooks.context?.peerChannelMemberCategoriesContextsManager.updateMemberAdminRights(peerId: id, memberId: adminId, adminRights: rights, rank: rank, guardBotId: guardBotId) ?? .fail(.generic)
            store.requests.set((request |> deliverOnMainQueue).start(error: { send(event, Self.detailedAdminError($0)) }, completed: {
                host?.notifyUpdated(rights, call)
                send(event, "")
            }), forKey: "edit:\(id.toInt64()):\(adminId.toInt64())")
        case .channelAdminAddMember(let inputPeerId, let inputAdminId, let event):
            guard let id = LoomAppDataRecords.peerId(inputPeerId), let adminId = LoomAppDataRecords.peerId(inputAdminId) else { return }
            let request = hooks.context?.peerChannelMemberCategoriesContextsManager.addMembers(peerId: id, memberIds: [adminId]) ?? .fail(.generic)
            store.requests.set((request |> deliverOnMainQueue).start(next: { _ in send(event, "") }, error: { error in
                switch error {
                case .notMutualContact, .limitExceeded, .tooMuchJoined, .generic, .kicked:
                    host?.openPrivacyLimited(id, adminId, nil)
                case let .restricted(peer):
                    host?.openPrivacyLimited(id, adminId, peer)
                default: break
                }
                send(event, "failed")
            }), forKey: "edit:\(id.toInt64()):\(adminId.toInt64())")
        case .channelAdminJoinRequests(let inputPeerId, let inputAdminId, let inputEvent, let inputOn):
            guard let id = LoomAppDataRecords.peerId(inputPeerId), let adminId = LoomAppDataRecords.peerId(inputAdminId) else { return }
            let event = inputEvent, guardBotId: PeerId? = inputOn ? adminId : nil
            _ = (engine.peers.toggleChannelJoinRequest(peerId: id, enabled: true, guardBotId: guardBotId) |> deliverOnMainQueue).start(error: { _ in send(event, "failed") }, completed: { send(event, "") })
        case .channelAdminAddGroupAdmin(let inputPeerId, let inputAdminId, let event):
            guard let id = LoomAppDataRecords.peerId(inputPeerId), let adminId = LoomAppDataRecords.peerId(inputAdminId) else { return }
            store.requests.set((engine.peers.addGroupAdmin(peerId: id, adminId: adminId) |> deliverOnMainQueue).start(error: { _ in send(event, "failed") }, completed: { send(event, "") }), forKey: "edit:\(id.toInt64()):\(adminId.toInt64())")
        case .channelAdminRemoveGroupAdmin(let inputPeerId, let inputAdminId, let event):
            guard let id = LoomAppDataRecords.peerId(inputPeerId), let adminId = LoomAppDataRecords.peerId(inputAdminId) else { return }
            store.requests.set((engine.peers.removeGroupAdmin(peerId: id, adminId: adminId) |> deliverOnMainQueue).start(error: { _ in send(event, "failed") }, completed: {
                host?.notifyUpdated(nil, call)
                send(event, "")
            }), forKey: "edit:\(id.toInt64()):\(adminId.toInt64())")
        case .channelAdminUpgrade(let inputPeerId, let inputAdminId, let inputEvent, let inputRights, let inputRank, let inputGuardBot):
            guard let id = LoomAppDataRecords.peerId(inputPeerId), let adminId = LoomAppDataRecords.peerId(inputAdminId) else { return }
            let event = inputEvent, rights = TelegramChatAdminRights(rights: Self.adminRightFlags((inputRights.map(Value.list) ?? .null))), rank = inputRank, guardBotId: PeerId? = inputGuardBot ? adminId : nil
            let members = hooks.members
            let signal = engine.peers.convertGroupToSupergroup(peerId: id) |> mapError(Self.convertErrorCode)
                |> mapToSignal { [weak context = hooks.context] upgraded -> Signal<PeerId, String> in
                    (context?.peerChannelMemberCategoriesContextsManager.updateMemberAdminRights(peerId: upgraded, memberId: adminId, adminRights: rights, rank: rank, guardBotId: guardBotId) ?? .fail(.generic)) |> mapError(Self.detailedAdminError) |> map { _ in upgraded }
                } |> mapToSignal { upgraded -> Signal<PeerId, String> in
                    guard let members else { return .single(upgraded) }
                    return members(upgraded, .admins, 100) |> filter { !$0.loading } |> take(1) |> map { _ in upgraded } |> castError(String.self)
                } |> deliverOnMainQueue
            store.requests.set(signal.start(next: { upgraded in
                host?.notifyUpgraded(upgraded, call) {}
                send(event, "")
            }, error: { send(event, $0) }), forKey: "edit:\(id.toInt64()):\(adminId.toInt64())")
        case .channelAdminUpgradeForTransfer(let inputPeerId, let event):
            guard let id = LoomAppDataRecords.peerId(inputPeerId) else { return }
            store.requests.set((engine.peers.convertGroupToSupergroup(peerId: id) |> deliverOnMainQueue).start(next: { upgraded in
                host?.notifyUpgraded(upgraded, call) {
                    if !event.isEmpty { call.send(event, ["", .peerKey(upgraded)]) }
                }
            }, error: { error in
                if !event.isEmpty { call.send(event, [.string(Self.convertErrorCode(error)), .null]) }
            }), forKey: "upgradeTransfer:\(id.toInt64())")
        case .channelAdminTransfer(let inputPeerId, let inputAdminId, let inputEvent, let inputTitle, let inputDesc, let inputErrors):
            guard let id = LoomAppDataRecords.peerId(inputPeerId), let adminId = LoomAppDataRecords.peerId(inputAdminId) else { return }
            let event = inputEvent, title = inputTitle, desc = inputDesc
            var errors: [String: String] = [:]
            for (k, v) in inputErrors { errors[k] = v.text }
            hooks.requestPassword(title, desc, call) { [weak context = hooks.context] password in
                (context?.peerChannelMemberCategoriesContextsManager.transferOwnership(peerId: id, memberId: adminId, password: password) ?? .fail(.generic)) |> deliverOnMainQueue |> ignoreValues |> `catch` { error -> Signal<Never, LoomPasswordCheckError> in
                    if case .invalidPassword = error { return .fail(.wrong) }
                    if let text = errors[Self.ownershipTransferErrorCode(error)], !text.isEmpty { return .fail(.custom(text)) }
                    return .fail(.generic)
                } |> afterCompleted { if !event.isEmpty { call.send(event, []) } }
            }
        case .channelAdminTwoStep: host?.openTwoStep()
        case .recentActionsRequest(let inputQuery, let inputSelection):
            let query = inputQuery, filter = RecentActionsFilter((inputSelection.map(Value.record) ?? .null))
            host?.eventLog.setQuery(call, query)
            if let origin = call.origin, let eventLog = store.eventLogs[ObjectIdentifier(origin)] {
                eventLog.setFilter(.init(query: query.isEmpty ? nil : query, events: filter.selectedFlags, adminPeerIds: filter.selectedAdmins))
            }
        case .recentActionsLatest: host?.eventLog.latest(call)
        case .recentActionsRevealRows(let inputExpandedDeletions, let inputUnhiddenMedia):
            host?.eventLog.reveal(call, (inputExpandedDeletions).map(\.text), (inputUnhiddenMedia).map(\.text))
        case .recentActionsOpenPeer(let inputId):
            guard let id = LoomAppDataRecords.peerId(inputId) else { return }
            host?.eventLog.openPeer(call, id)
        case .recentActionsFocusMessage(let id):
            host?.eventLog.focusMessage(call, id)
        case .recentActionsPlayAudio: host?.eventLog.playAudio(call)
        case .recentActionsRestoreAudio: host?.eventLog.restoreAudio(call)
        default: break
        }
    }

    func startRecentActions(_ call: LoomCall, _ emit: @escaping (Value) -> Void) -> () -> Void {
        guard let host = hooks.channelAdminHost(), let peerId = host.eventLog.peerId(call), let origin = call.origin else {
            emit(.null)
            return {}
        }
        let key = ObjectIdentifier(origin), store = channelAdminStore
        let eventLog = engine.peers.channelAdminEventLog(peerId: peerId)
        store.eventLogs[key] = eventLog
        let unbind = host.eventLog.bind(call, { [weak eventLog] in eventLog?.loadMoreEntries() }, { status in
            emit(["status": .string(status)])
        })
        let disposable = (eventLog.get() |> deliverOnMainQueue).start(next: { result in
            host.eventLog.push(call, result.0, result.1, result.2 == .initial, result.3)
        })
        return {
            disposable.dispose()
            unbind()
            if store.eventLogs[key] === eventLog { store.eventLogs[key] = nil }
        }
    }

    func openRecentActionsFilters(_ requestWrite: LoomWriteRequest, _ call: LoomCall) {
        guard case .recentActionsOpenFilters(let inputSelection) = requestWrite.fields else { return }
        guard let host = hooks.channelAdminHost(), let peerId = host.eventLog.peerId(call), let members = hooks.members else {
            return call.fail("unsupported")
        }
        let selection = (inputSelection.map(Value.record) ?? .null)
        let signal = members(peerId, .admins, 5000) |> filter { !$0.loading || !$0.participants.isEmpty } |> take(1) |> deliverOnMainQueue
        call.onCancel(signal.start(next: { page in
            host.eventLog.openFilters(call, page.participants, selection)
            call.reply(.null)
        }).dispose)
    }
}
