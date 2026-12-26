import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

public struct LoomAppDataAvatarVideo {
    public let peer: Peer, resource: MediaResource, startTimestamp: Double?, source: String
}

extension LoomAppDataAccountBackend {
    func avatarVideo(_ id: PeerId) -> AppDataSignal {
        guard let peerPhotos = hooks.peerPhotos else { return .single(.emptyUpdate) }
        return combineLatest(engine.data.subscribe(EngineItem.Peer.Peer(id: id)), peerPhotos(id)) |> map { peer, photos -> LoomAppDataUpdate in
            guard let peer = peer?._asPeer(), peer.profileImageRepresentations.first?.hasVideo == true, let video = photos.first?.image.videoRepresentations.last else {
                return .emptyUpdate
            }
            let resourceId = video.resource.id.stringRepresentation
            let source = "peerHeader:avatarVideo:" + resourceId
            return LoomAppDataUpdate(.record([
                "id": .string(resourceId),
                "source": .string(source),
                "startTimestamp": video.startTimestamp.map(Value.double) ?? .null,
            ]), native: LoomAppDataAvatarVideo(peer: peer, resource: video.resource, startTimestamp: video.startTimestamp, source: source))
        } |> distinctUntilChanged(isEqual: { $0.value == $1.value })
    }

    func expandedPhoto(_ id: PeerId) -> AppDataSignal {
        let engine = engine
        return engine.data.subscribe(EngineItem.Peer.Peer(id: id)) |> mapToSignal { peer -> AppDataSignal in
            guard let peer = peer?._asPeer(), let large = peer.largeProfileImage else {
                return .single(.emptyUpdate)
            }
            let resource = large.resource
            let resourceId = resource.id.stringRepresentation
            let mediaId = MediaId(namespace: Namespaces.Media.LocalImage, id: Int64(resourceId.hashValue))
            let image = TelegramMediaImage(imageId: mediaId, representations: peer.profileImageRepresentations, immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
            let peerReference = PeerReference(peer)
            let reference: ImageMediaReference = peerReference.map { .avatarList(peer: $0, media: image) } ?? .standalone(media: image)
            let photoKey = "peerHeader:expandedPhoto:" + resourceId
            let backdropKey = "peerHeader:expandedBackdrop:" + resourceId
            let dimensions = large.dimensions
            let images = LoomAppDataImages([:], photos: [photoKey: reference, backdropKey: reference])
            let fetch = peerReference.map { ref in
                [peer.largeProfileImage, peer.smallProfileImage].compactMap { $0 }.map {
                    engine.resources.fetch(reference: .avatar(peer: ref, resource: $0.resource), userLocation: .peer(peer.id), userContentType: .avatar)
                }
            } ?? []
            let resourceData: Signal<EngineMediaResource.ResourceData, NoError> = engine.resources.data(id: EngineMediaResource.Id(resource.id))
            let status: Signal<(ready: Bool, complete: Bool), NoError> = resourceData
                |> map { (ready: $0.isComplete || $0.availableSize > 0, complete: $0.isComplete) }
                |> distinctUntilChanged(isEqual: { $0.ready == $1.ready && $0.complete == $1.complete })
            return Signal { subscriber in
                let disposables = DisposableSet()
                for signal in fetch { disposables.add(signal.start()) }
                disposables.add(status.start(next: { state in
                    subscriber.putNext(LoomAppDataUpdate(.record([
                        "id": .string(resourceId),
                        "width": .double(Double(dimensions.width)),
                        "height": .double(Double(dimensions.height)),
                        "photo": .string("media:" + photoKey),
                        "backdrop": state.complete ? .string("media:" + backdropKey) : .null,
                        "ready": .bool(state.ready),
                        "complete": .bool(state.complete),
                    ]), native: images))
                }))
                return disposables
            }
        }
    }

    func onlineCounts(_ id: PeerId, mode: String) -> AppDataSignal {
        guard let members = hooks.context?.peerChannelMemberCategoriesContextsManager else { return .single(.emptyUpdate) }
        guard mode == "recent" else {
            return members.recentOnlineSmallCounts(peerId: id) |> distinctUntilChanged(isEqual: { $0 == $1 })
                |> map { LoomAppDataUpdate(["recent": .int(Int($0.recent)), "total": .int(Int($0.total))]) }
        }
        return members.recentOnline(peerId: id) |> distinctUntilChanged |> map { LoomAppDataUpdate(["recent": .int(Int($0)), "total": .null]) }
    }
}
