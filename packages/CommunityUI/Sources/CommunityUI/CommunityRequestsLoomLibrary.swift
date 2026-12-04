import Cocoa
import InputDataUI
import LoomCore
import LoomTelegram
import Postbox
import ShortPeerRow
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramUtils

enum CommunityRequestsLoomLibrary {
    struct Snapshot {
        var requests: [CommunityPeerRequest]?
        var peers: [PeerId: EnginePeer] = [:]
        var memberCounts: [PeerId: Int32] = [:]
        var approvalRequired = false

        var record: Value {
            let rows = requests.map { requests in
                requests.map { request -> Value in
                    let chat = peers[request.peerId]?._asPeer()
                    let requester = peers[request.requestedBy]?._asPeer()
                    return .record([
                        "id": .string(String(request.peerId.toInt64())),
                        "title": chat.map { .string($0.displayTitle) } ?? .null,
                        "requester": requester.map { .string($0.compactDisplayTitle) } ?? .null,
                        "avatar": .string(LoomPeerAvatars.name(request.peerId)),
                        "members": memberCounts[request.peerId].map { .int(Int($0)) } ?? .null,
                        "visible": .bool(request.isVisible),
                    ])
                }
            }
            return .record([
                "approvalRequired": .bool(approvalRequired),
                "requests": rows.map(Value.list) ?? .null,
            ])
        }
    }

    static func avatarSource(context: any AccountContextProtocol) -> LoomPeerAvatars {
        LoomPeerAvatars(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages) { _ in
            .avatar(14)
        }
    }

    static func make(context: any AccountContextProtocol, communityId: PeerId) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.communityRequests])
        let images = avatarSource(context: context)
        let requests = context.engine.peers.communityPeerLinkRequestsContext(communityId: communityId)
        var snapshot = Snapshot()

        libraries.implementSource("communityRequests.state") { _, call, update in
            if let view = call.origin as? NSView, let screen = LoomScreenController.owner(of: view) {
                screen.images = images
            }
            let approvalRequired = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: communityId))
            |> map { peer in
                guard case let .community(community) = peer else { return false }
                return community.defaultBannedRights?.flags.contains(.banManageLinkedPeers) == true
            }
            |> distinctUntilChanged

            let memberCounts = requests.state
            |> map { Set($0.requests.map(\.peerId)) }
            |> distinctUntilChanged
            |> deliverOnMainQueue
            |> mapToSignal { ids -> Signal<[PeerId: Int32], NoError> in
                if ids.isEmpty { return .single([:]) }
                for id in ids {
                    context.account.viewTracker.forceUpdateCachedPeerData(peerId: id)
                }
                return context.engine.data.subscribe(EngineDataMap(ids.map { TelegramEngine.EngineData.Item.Peer.CachedData(id: $0) }))
                |> map { cachedMap in
                    cachedMap.compactMapValues { cached -> Int32? in
                        if let channel = cached as? CachedChannelData {
                            return channel.participantsSummary.memberCount
                        }
                        if let group = cached as? CachedGroupData, let participants = group.participants {
                            return Int32(participants.participants.count)
                        }
                        return nil
                    }
                }
            }

            let disposable = (combineLatest(approvalRequired, requests.state, memberCounts) |> deliverOnMainQueue).start(next: { approval, state, counts in
                snapshot = Snapshot(requests: state.hasLoadedOnce ? state.requests : nil,
                                    peers: state.peers, memberCounts: counts, approvalRequired: approval)
                images.update(state.peers.values.map { $0._asPeer() })
                update(snapshot.record)
            })
            return { disposable.dispose() }
        }

        libraries.implementAction("communityRequests.update") { args, _ in
            guard let id = Int64(args[0].text),
                  let request = snapshot.requests?.first(where: { $0.peerId == PeerId(id) }) else { return }
            requests.update(request, action: args[1].isTruthy ? .approve : .deny)
        }
        libraries.implementAction("communityRequests.updateAll") { args, _ in
            requests.updateAll(action: args[0].isTruthy ? .approve : .deny)
        }
        libraries.implementAction("communityRequests.loadMore") { _, _ in
            requests.loadMore()
        }
        libraries.implementAction("communityRequests.previewPrivate") { args, call in
            guard let id = Int64(args[0].text),
                  let request = snapshot.requests?.first(where: { $0.peerId == PeerId(id) && !$0.isVisible }) else { return }
            let event = args[1].text
            guard let preview = CommunityPrivateChatController(
                context: context,
                chatPeer: snapshot.peers[request.peerId]?._asPeer(),
                requestedBy: snapshot.peers[request.requestedBy]?._asPeer(),
                memberCount: snapshot.memberCounts[request.peerId],
                messageOwner: { call.send(event, [.string(String(request.requestedBy.toInt64()))]) }
            ) else { return }
            showModal(with: preview, for: context.window)
        }

        return libraries
    }
}
