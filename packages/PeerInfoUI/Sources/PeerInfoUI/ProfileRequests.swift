import InputDataUI
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramMedia
import TelegramUtils

final class PeerInfoRequests: LoomBoundLibrary, LoomPageBackend {
    private var common: GroupsInCommonContext?
    init() {}
    init?(_: LoomScreenArguments) {}
    func attach(_ screen: LoomScreenController) { _ = screen.hostObject("page") { self } }

    func observe(_ read: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        func answer(_ value: String, _ source: (PeerId) -> AppDataSignal) -> () -> Void {
            ((backend.peerId(value).map { backend.visible($0, source($0)) } ?? .single(.emptyUpdate)) |> deliverOnMainQueue).start(next: emit).dispose
        }
        switch read.fields {
        case let .expandedPhoto(value): return answer(value) { Self.expandedPhoto($0, backend.engine) }
        case let .avatarVideo(value): return answer(value) { Self.avatarVideo($0, call, backend) }
        case let .onlineCounts(value, mode): return answer(mode.isEmpty ? "" : value) { Self.onlineCounts($0, mode: mode, backend) }
        case let .historyVisibility(value): return answer(value) { id in
            backend.engine.loomProfileView(peerId: id) |> map { view in
                let data = view.cachedData as? CachedChannelData, channel = peerViewMainPeer(view) as? TelegramChannel
                return LoomAppDataUpdate(["visible": .bool(data?.flags.contains(.preHistoryEnabled) ?? false), "title": .string(channel?.title ?? ""), "linked": .bool(LoomAppDataAccountBackend.discussionPeerId(data) != nil), "canUnlink": .bool(channel?.adminRights != nil && channel?.hasPermission(.pinMessages) == true)])
            } |> distinctUntilChanged(isEqual: { $0.value == $1.value })
        }
        case let .groupsInCommon(value): return answer(value) { id in
            AppDataSignal { [weak self] subscriber in
                let context = GroupsInCommonContext(account: backend.engine.account, peerId: id)
                self?.common = context
                return (combineLatest(queue: .mainQueue(), context.state, backend.hooks.visibility) |> map { groups, visibility in
                    let peers = groups.peers.filter { visibility.isVisible($0.peerId) }.compactMap(\.chatMainPeer)
                    let more: Value = if case let .ready(canLoadMore) = groups.dataState { .bool(canLoadMore) } else { .null }
                    return LoomAppDataUpdate(["peers": .list(peers.map { ["id": .peerKey($0.id), "title": .string(LoomTelegramReadHooks.peerDisplayTitle($0))] }), "hasMore": more], native: peers)
                }).start(next: subscriber.putNext)
            }
        }
        case let .recommendedBots(value): return answer(value) { id in
            backend.engine.peers.recommendedBots(peerId: id) |> map { result in
                let bots = result?.bots
                return LoomAppDataUpdate(["ready": true, "bots": bots.map { .list($0.map { PeerRecommendation.record($0, subscribers: nil) }) } ?? .null], native: bots?.map { $0._asPeer() })
            }
        }
        case let .recommendedChannels(value): return answer(value) { id in
            backend.engine.peers.recommendedChannels(peerId: id) |> map { result in
                let channels = result?.channels
                return LoomAppDataUpdate(["channels": channels.map { .list($0.map { PeerRecommendation.record($0.peer, subscribers: $0.subscribers) }) } ?? .null], native: channels?.map { $0.peer._asPeer() })
            }
        }
        default: return nil
        }
    }

    func perform(_ action: LoomActionRequest, _: LoomCall, _: LoomAppDataAccountBackend) -> Bool {
        if case .loadCommonGroups = action.fields { common?.loadMore() } else { return false }
        return true
    }

    private static func avatarVideo(_ id: PeerId, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> AppDataSignal {
        guard let context = (call.ownerScreen?.account as? any AccountContextProtocol) ?? (backend.hooks.context as? any AccountContextProtocol) else { return .single(.emptyUpdate) }
        let account = backend.engine.account
        return combineLatest(backend.engine.data.subscribe(EngineItem.Peer.Peer(id: id)), TelegramUtils.peerPhotos(context: context, peerId: id)) |> deliverOnMainQueue |> map { peer, photos -> LoomAppDataUpdate in
            guard let peer = peer?._asPeer(), peer.profileImageRepresentations.first?.hasVideo == true, let video = photos.first?.image.videoRepresentations.last else { return .emptyUpdate }
            let resourceId = video.resource.id.stringRepresentation, source = "peerHeader:avatarVideo:" + resourceId
            if let screen = call.ownerScreen {
                LoomMediaPlayerLayer.attach(source: source, resourceId: resourceId, makePlayer: {
                    let ref: MediaResourceReference = PeerReference(peer).map { .avatar(peer: $0, resource: video.resource) } ?? .standalone(resource: video.resource)
                    let player = MediaPlayer(postbox: account.postbox, userLocation: .peer(peer.id), userContentType: .avatar, reference: ref, streamable: true, video: true, preferSoftwareDecoding: false, enableSound: false, fetchAutomatically: true)
                    player.actionAtEnd = .loop(nil)
                    if let ts = video.startTimestamp { player.seek(timestamp: ts) }
                    return player
                }, to: screen, current: screen.layers) { screen.layers = $0 }
            }
            return LoomAppDataUpdate(.record(["id": .string(resourceId), "source": .string(source), "startTimestamp": video.startTimestamp.map(Value.double) ?? .null]))
        } |> distinctUntilChanged(isEqual: { $0.value == $1.value })
    }

    private static func expandedPhoto(_ id: PeerId, _ engine: TelegramEngine) -> AppDataSignal {
        engine.data.subscribe(EngineItem.Peer.Peer(id: id)) |> mapToSignal { peer -> AppDataSignal in
            guard let peer = peer?._asPeer(), let large = peer.largeProfileImage else { return .single(.emptyUpdate) }
            let resource = large.resource, resourceId = resource.id.stringRepresentation, dimensions = large.dimensions
            let image = TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: Int64(resourceId.hashValue)), representations: peer.profileImageRepresentations, immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
            let peerReference = PeerReference(peer), reference: ImageMediaReference = peerReference.map { .avatarList(peer: $0, media: image) } ?? .standalone(media: image)
            let photoKey = "peerHeader:expandedPhoto:" + resourceId, backdropKey = "peerHeader:expandedBackdrop:" + resourceId, images = LoomAppDataImages([:], photos: [photoKey: reference, backdropKey: reference])
            let fetch = peerReference.map { ref in [peer.largeProfileImage, peer.smallProfileImage].compactMap { $0 }.map { engine.resources.fetch(reference: .avatar(peer: ref, resource: $0.resource), userLocation: .peer(peer.id), userContentType: .avatar) } } ?? []
            return Signal { subscriber in
                let disposables = DisposableSet()
                fetch.forEach { disposables.add($0.start()) }
                disposables.add(((engine.resources.data(id: EngineMediaResource.Id(resource.id)) as Signal<EngineMediaResource.ResourceData, NoError>) |> map { [$0.isComplete || $0.availableSize > 0, $0.isComplete] } |> distinctUntilChanged).start(next: { state in
                    subscriber.putNext(LoomAppDataUpdate(.record(["id": .string(resourceId), "width": .double(Double(dimensions.width)), "height": .double(Double(dimensions.height)), "photo": .string("media:" + photoKey), "backdrop": state[1] ? .string("media:" + backdropKey) : .null, "ready": .bool(state[0]), "complete": .bool(state[1])]), native: images))
                }))
                return disposables
            }
        }
    }

    private static func onlineCounts(_ id: PeerId, mode: String, _ backend: LoomAppDataAccountBackend) -> AppDataSignal {
        guard let members = backend.hooks.context?.peerChannelMemberCategoriesContextsManager else { return .single(.emptyUpdate) }
        guard mode == "recent" else { return members.recentOnlineSmallCounts(peerId: id) |> distinctUntilChanged(isEqual: { $0 == $1 }) |> map { LoomAppDataUpdate(["recent": .int(Int($0.recent)), "total": .int(Int($0.total))]) } }
        return members.recentOnline(peerId: id) |> distinctUntilChanged |> map { LoomAppDataUpdate(["recent": .int(Int($0)), "total": .null]) }
    }
}
