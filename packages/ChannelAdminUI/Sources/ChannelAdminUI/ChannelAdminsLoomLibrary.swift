import Cocoa
import TGUIKit
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramContext
import TelegramUtils
import Localization
import InputDataUI
import ShortPeerRow
import SelectPeersUI
import ChatUI
import AlertsUI
import LoomCore
import LoomTelegram

public enum ChannelAdminsLoomLibrary {
    public struct Local: Equatable {
        public var editing: Bool = false
        public var signature: Bool?
        public var showProfile: Bool?
        public init(editing: Bool = false, signature: Bool? = nil, showProfile: Bool? = nil) {
            self.editing = editing
            self.signature = signature
            self.showProfile = showProfile
        }
    }

    public struct Admin: Equatable {
        public var id: PeerId
        public var title: String
        public var status: String
        public var editable: Bool
        public init(id: PeerId, title: String, status: String, editable: Bool) {
            self.id = id
            self.title = title
            self.status = status
            self.editable = editable
        }
    }

    public struct Model: Equatable {
        public var ready: Bool = false
        public var group: Bool = false
        public var events: Bool = false
        public var antispam: Bool = false
        public var antispamOn: Bool = false
        public var canAdd: Bool = false
        public var creator: Bool = false
        public var canSign: Bool = false
        public var signed: Bool = false
        public var showProfile: Bool = false
        public var admins: [Admin] = []
        public init() {}
    }

    public static func value(_ model: Model, local: Local) -> Value {
        .record([
            "ready": .bool(model.ready),
            "group": .bool(model.group),
            "events": .bool(model.events),
            "antispam": .bool(model.antispam),
            "antispamOn": .bool(model.antispamOn),
            "canAdd": .bool(model.canAdd),
            "canSign": .bool(model.canSign),
            "sign": .bool(local.signature ?? model.signed),
            "show": .bool(local.showProfile ?? model.showProfile),
            "editing": .bool(local.editing),
            "title": .string(local.editing ? "Navigation.Done" : "Navigation.Edit"),
            "enabled": .bool(true),
            "hidden": .bool(!model.creator),
            "admins": .list(model.admins.map { admin in
                .record([
                    "id": .string(String(admin.id.toInt64())),
                    "avatar": .string(LoomPeerAvatars.name(admin.id)),
                    "title": .string(admin.title),
                    "status": .string(admin.status),
                    "editable": .bool(admin.editable),
                ])
            }),
        ])
    }

    static func status(_ participant: RenderedChannelParticipant) -> String {
        switch participant.participant {
        case .creator:
            return L.admins.owner
        case let .member(_, _, adminInfo, _, _, _):
            if let adminInfo, let peer = participant.peers[adminInfo.promotedBy] {
                return L.channel.adminsPromotedBy(peer._asPeer().displayTitle)
            }
            return L.admins.admin
        }
    }

    static func model(context: any AccountContextProtocol, view: PeerView, participants: [RenderedChannelParticipant]?) -> Model {
        var model = Model()
        let accountPeerId = context.peerId
        let participants = (participants ?? []).sorted(by: <)
        func admins(creator: Bool) -> [Admin] {
            participants.map { participant in
                let editable: Bool
                switch participant.participant {
                case .creator:
                    editable = false
                case let .member(id, _, adminInfo, _, _, _):
                    if id == accountPeerId {
                        editable = false
                    } else if let adminInfo {
                        editable = creator || adminInfo.promotedBy == accountPeerId
                    } else {
                        editable = false
                    }
                }
                return Admin(id: participant.peer.id, title: participant.peer._asPeer().displayTitle, status: status(participant), editable: editable)
            }
        }
        if let peer = view.peers[view.peerId] as? TelegramChannel, let cachedData = view.cachedData as? CachedChannelData {
            var isGroup = false
            if case .group = peer.info {
                isGroup = true
            }
            let configuration = AntiSpamBotConfiguration.with(appConfiguration: context.appConfiguration)
            let members = cachedData.participantsSummary.memberCount ?? 0
            model.ready = true
            model.group = isGroup
            model.events = true
            model.creator = peer.flags.contains(.isCreator)
            model.antispam = isGroup && TelegramUtilsHooks.shared.peerIsForum(peer) && members >= configuration.group_size_min
            model.antispamOn = cachedData.flags.contains(.antiSpamEnabled)
            model.canAdd = peer.hasPermission(.addAdmins)
            model.admins = admins(creator: peer.flags.contains(.isCreator))
            if !isGroup, case let .broadcast(info) = peer.info, peer.hasPermission(.changeInfo) {
                model.canSign = true
                model.signed = info.flags.contains(.messagesShouldHaveSignatures)
                model.showProfile = info.flags.contains(.messagesShouldHaveProfiles)
            }
        } else if let peer = view.peers[view.peerId] as? TelegramGroup {
            var creator = false
            if case .creator = peer.role {
                creator = true
            }
            model.ready = true
            model.group = true
            model.canAdd = creator
            model.admins = admins(creator: creator)
        }
        return model
    }

    private final class Store {
        let local = ValuePromise(Local(), ignoreRepeated: true)
        var current = Local() {
            didSet { local.set(current) }
        }
        var view: PeerView?
        let disposables = DisposableSet()
        let remove = MetaDisposable()

        deinit {
            disposables.dispose()
            remove.dispose()
        }
    }

    private static func commitSignatures(context: any AccountContextProtocol, peerId: PeerId, local: Local, view: PeerView?) {
        guard let peer = view.flatMap(peerViewMainPeer) as? TelegramChannel, case let .broadcast(info) = peer.info else { return }
        let sign = local.signature ?? info.flags.contains(.messagesShouldHaveSignatures)
        let show = local.showProfile ?? info.flags.contains(.messagesShouldHaveProfiles)
        if sign != info.flags.contains(.messagesShouldHaveSignatures) || show != info.flags.contains(.messagesShouldHaveProfiles) {
            _ = context.engine.peers.toggleShouldChannelMessagesSignatures(peerId: peerId, signaturesEnabled: sign, profilesEnabled: show).startStandalone()
        }
    }

    private final class Commit {
        let run: () -> Void
        init(_ run: @escaping () -> Void) { self.run = run }
        deinit { run() }
    }

    static func adminModal<C: AccountContextProtocol>(_ context: C, peerId: PeerId, adminId: PeerId, participant: ChannelParticipant?, upgraded: @escaping (PeerId, @escaping () -> Void) -> Void) -> ModalViewController? {
        var native: [String: Any] = [
            "peerId": peerId,
            "adminId": adminId,
            "upgradedToSupergroup": upgraded,
        ]
        if let participant {
            native["initialParticipant"] = participant
        }
        return LoomScreens.modal("channel.admin", context: context, native: native)
    }

    static func chat<C: AccountContextProtocol>(_ context: C, peerId: PeerId) -> (ViewController, Signal<Bool, NoError>) {
        let controller = ChatController(context: context, chatLocation: .peer(peerId))
        return (controller, controller.ready.get())
    }

    static func groupAdmins(_ peerView: PeerView, context: any AccountContextProtocol) -> [RenderedChannelParticipant]? {
        guard let cachedData = peerView.cachedData as? CachedGroupData, let participants = cachedData.participants else {
            return nil
        }
        var creatorPeer: Peer?
        for participant in participants.participants {
            if let peer = peerView.peers[participant.peerId], case .creator = participant {
                creatorPeer = peer
            }
        }
        guard let creator = creatorPeer else {
            return nil
        }
        var result: [RenderedChannelParticipant] = []
        for participant in participants.participants {
            guard let peer = peerView.peers[participant.peerId] else { continue }
            switch participant {
            case .creator:
                result.append(RenderedChannelParticipant(participant: .creator(id: peer.id, adminInfo: nil, rank: nil), peer: .init(peer)))
            case .admin:
                var peers: [PeerId: EnginePeer] = [:]
                peers[creator.id] = .init(creator)
                peers[peer.id] = .init(peer)
                result.append(RenderedChannelParticipant(participant: .member(id: peer.id, invitedAt: 0, adminInfo: ChannelParticipantAdminInfo(rights: TelegramChatAdminRights(rights: .internal_groupSpecific), promotedBy: creator.id, canBeEditedByAccountPeer: creator.id == context.account.peerId), banInfo: nil, rank: nil, subscriptionUntilDate: nil), peer: .init(peer), peers: peers))
            case .member:
                break
            }
        }
        return result
    }

    static func make(context: any AccountContextProtocol, peerId: PeerId) -> LoomLibraries {
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        let store = Store()
        weak var screenRef: LoomScreenController?
        var participants: [PeerId: RenderedChannelParticipant] = [:]

        let peerView = Promise<PeerView>()
        peerView.set(context.account.viewTracker.peerView(peerId))
        let admins = ValuePromise<[RenderedChannelParticipant]?>(nil)

        let antiSpamBotConfiguration = AntiSpamBotConfiguration.with(appConfiguration: context.appConfiguration)
        if let antiSpamBotId = antiSpamBotConfiguration.antiSpamBotId {
            store.disposables.add((context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: antiSpamBotId))
            |> mapToSignal { peer -> Signal<Never, NoError> in
                if peer != nil {
                    return .never()
                }
                return context.engine.peers.updatedRemotePeer(peer: .user(id: antiSpamBotId.id._internalGetInt64Value(), accessHash: 0))
                |> ignoreValues
                |> `catch` { _ -> Signal<Never, NoError> in .never() }
            }).start())
        }

        if peerId.namespace == Namespaces.Peer.CloudChannel {
            let (disposable, _) = context.peerChannelMemberCategoriesContextsManager.admins(peerId: peerId, updated: { membersState in
                if case .loading = membersState.loadingState, membersState.list.isEmpty {
                    admins.set(nil)
                } else {
                    admins.set(membersState.list)
                }
            })
            store.disposables.add(disposable)
        } else {
            store.disposables.add((peerView.get() |> map { groupAdmins($0, context: context) }).start(next: { list in
                admins.set(list)
            }))
        }

        let commit = Commit { [weak store] in
            guard let store else { return }
            commitSignatures(context: context, peerId: peerId, local: store.current, view: store.view)
        }

        var upgradedToSupergroup: (PeerId, @escaping () -> Void) -> Void = { _, _ in }
        upgradedToSupergroup = { upgradedPeerId, f in
            guard let navigation = screenRef?.navigationController else { return }
            let (chatController, ready) = chat(context, peerId: upgradedPeerId)
            navigation.removeAll()
            navigation.push(chatController, false, style: Optional.none)
            _ = (ready |> filter { $0 } |> take(1) |> deliverOnMainQueue |> ignoreValues).start(completed: { [weak navigation] in
                if let controller = LoomScreens.controller("channel.admins", context: context, state: ["peerId": .int(Int(upgradedPeerId.toInt64()))]) {
                    navigation?.push(controller, false, style: Optional.none)
                }
                f()
            })
        }
        let upgraded: (PeerId, @escaping () -> Void) -> Void = { peerId, f in upgradedToSupergroup(peerId, f) }

        func adminId(_ value: Value?) -> PeerId? {
            guard let value else { return nil }
            return (value.asInt.map { Int64($0) } ?? Int64(value.text)).map { PeerId($0) }
        }

        libraries.implementSource("channelAdmins.state") { _, call, update in
            let screen = (call.origin as? NSView).flatMap { LoomScreenController.owner(of: $0) }
            screenRef = screen
            let avatars = screen.map { screen -> LoomPeerAvatars in
                if let avatars = screen.images as? LoomPeerAvatars { return avatars }
                let avatars = LoomPeerAvatars(account: context.account, fallback: screen.images)
                screen.images = avatars
                return avatars
            }
            let disposable = (combineLatest(queue: .mainQueue(), peerView.get(), admins.get(), store.local.get())).start(next: { view, list, local in
                _ = commit
                store.view = view
                participants = Dictionary((list ?? []).map { ($0.peer.id, $0) }, uniquingKeysWith: { lhs, _ in lhs })
                avatars?.update((list ?? []).map { $0.peer._asPeer() })
                update(value(model(context: context, view: view, participants: list), local: local))
            })
            return { disposable.dispose() }
        }
        libraries.implementAction("channelAdmins.toggleEditing") { _, _ in
            store.current.editing.toggle()
        }
        libraries.implementAction("channelAdmins.setSignatures") { args, _ in
            guard args.count > 1 else { return }
            store.current.signature = args[0].isTruthy
            store.current.showProfile = args[1].isTruthy
        }
        libraries.implementAction("channelAdmins.toggleAntispam") { args, _ in
            _ = showModalProgress(signal: context.engine.peers.toggleAntiSpamProtection(peerId: peerId, enabled: args.first?.isTruthy == true), for: context.window).start()
        }
        libraries.implementAction("channelAdmins.eventLog") { _, _ in
            _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)) |> deliverOnMainQueue).startStandalone(next: { peer in
                guard let peer, let navigation = screenRef?.navigationController,
                      let controller = ChannelEventLogLoomController(context, peer: peer) else { return }
                navigation.push(controller)
            })
        }
        libraries.implementAction("channelAdmins.open") { args, _ in
            guard let id = adminId(args.first), let participant = participants[id] else { return }
            if let controller = adminModal(context, peerId: peerId, adminId: id, participant: participant.participant, upgraded: upgraded) {
                showModal(with: controller, for: context.window)
            }
        }
        libraries.implementAction("channelAdmins.add") { _, _ in
            let behavior = peerId.namespace == Namespaces.Peer.CloudGroup ? SelectGroupMembersBehavior(peerId: peerId, limit: 1) : SelectChannelMembersBehavior(peerId: peerId, peerChannelMemberContextsManager: context.peerChannelMemberCategoriesContextsManager, limit: 1)
            _ = (selectModalPeers(window: context.window, context: context, title: L.admins.addAdmin, limit: 1, behavior: behavior) |> map { $0.first }).start(next: { adminId in
                guard let adminId else { return }
                if let controller = adminModal(context, peerId: peerId, adminId: adminId, participant: behavior.participants[adminId]?.participant, upgraded: upgraded) {
                    showModal(with: controller, for: context.window)
                }
            })
        }
        libraries.implementAction("channelAdmins.remove") { args, _ in
            guard let id = adminId(args.first) else { return }
            if peerId.namespace == Namespaces.Peer.CloudGroup {
                store.remove.set(context.engine.peers.removeGroupAdmin(peerId: peerId, adminId: id).start())
            } else {
                store.remove.set((context.peerChannelMemberCategoriesContextsManager.updateMemberAdminRights(peerId: peerId, memberId: id, adminRights: nil, rank: nil)
                |> deliverOnMainQueue).start(error: { error in
                    _ = (peerView.get() |> take(1) |> deliverOnMainQueue).start(next: { view in
                        let peer = peerViewMainPeer(view)
                        alert(for: context.window, info: channelAdminRightsErrorText(error, isGroup: peer?.isGroup == true || peer?.isSupergroup == true))
                    })
                }))
            }
        }
        return libraries
    }
}
