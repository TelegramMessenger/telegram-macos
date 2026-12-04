import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import Localization
import TelegramContext
import LoomCore
import LoomTelegram

func communityAdminsRecord(community: TelegramCommunity?, admins: [RenderedChannelParticipant]?) -> Value {
    var ids: [Value] = []
    var roles: [String: Value] = [:]
    for participant in admins ?? [] {
        var creator = false
        var promoter = ""
        switch participant.participant {
        case .creator:
            creator = true
        case let .member(_, _, adminInfo, _, _, _):
            if let adminInfo = adminInfo {
                promoter = participant.peers[adminInfo.promotedBy]?._asPeer().displayTitle ?? ""
            }
        }
        let id = String(participant.peer.id.toInt64())
        ids.append(.string(id))
        roles[id] = .record(["creator": .bool(creator), "promoter": .string(promoter)])
    }
    return .record(["canAdd": .bool(community?.hasPermission(.changeInfo) == true), "loaded": .bool(admins != nil), "ids": .list(ids), "roles": .record(roles)])
}

func communityAdminsLoomLibrary(context: any AccountContextProtocol) -> LoomLibraries {
    let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
    var admins: [RenderedChannelParticipant]?
    func peerId(_ value: Value) -> PeerId? {
        return value.asInt.map { PeerId(Int64($0)) } ?? Int64(value.text).map { PeerId($0) }
    }
    libraries.implementSource("community.admins") { args, _, update in
        guard let communityId = args.first.flatMap(peerId) else {
            update(communityAdminsRecord(community: nil, admins: nil))
            return {}
        }
        var community: TelegramCommunity?
        let disposables = DisposableSet()
        let publish = { update(communityAdminsRecord(community: community, admins: admins)) }
        disposables.add((context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: communityId)) |> deliverOnMainQueue).start(next: { peer in
            if case let .community(c) = peer { community = c } else { community = nil }
            publish()
        }))
        let (adminsDisposable, _) = context.peerChannelMemberCategoriesContextsManager.admins(peerId: communityId, updated: { membersState in
            Queue.mainQueue().async {
                if case .loading = membersState.loadingState, membersState.list.isEmpty {
                    admins = nil
                } else {
                    admins = membersState.list
                }
                publish()
            }
        })
        disposables.add(adminsDisposable)
        return { disposables.dispose() }
    }
    libraries.implementAction("community.addAdmin") { args, _ in
        guard let communityId = args.first.flatMap(peerId) else { return }
        let excludePeerIds = (admins ?? []).map { $0.peer.id }
        _ = ((AppActions.perform(.communitySelectAdmin, context, (L.communityAdmins.addAdmin, excludePeerIds)) ?? .single([])) |> map { $0.first }).start(next: { adminId in
            if let adminId = adminId, let modal = CommunityAdminController(context, communityId: communityId, adminId: adminId, initialParticipant: nil) {
                showModal(with: modal, for: context.window)
            }
        })
    }
    libraries.implementAction("community.openAdmin") { args, _ in
        guard args.count > 1, let communityId = peerId(args[0]), let adminId = peerId(args[1]) else { return }
        let participant = admins?.first(where: { $0.peer.id == adminId })?.participant
        if let modal = CommunityAdminController(context, communityId: communityId, adminId: adminId, initialParticipant: participant) {
            showModal(with: modal, for: context.window)
        }
    }
    return libraries
}
