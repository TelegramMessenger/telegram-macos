import Cocoa
import TelegramContext
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
import TelegramCore


private struct PeerPhotos {
    public let photos: [TelegramPeerPhotoHolder]
    public let time: TimeInterval
}

public struct TelegramPeerPhotoHolder {
    public let value: TelegramPeerPhoto
    public let caption: String?
    public init(value: TelegramPeerPhoto, caption: String?) {
        self.value = value
        self.caption = caption
    }
}

private var peerAvatars:Atomic<[PeerId: PeerPhotos]> = Atomic(value: [:])
private let maxCachedPeerPhotos: Int = 200


public func syncPeerPhotos(peerId: PeerId) -> [TelegramPeerPhotoHolder] {
    return peerAvatars.with { $0[peerId].map { $0.photos } ?? [] }
}
public func resetPeerPhotos(peerId: PeerId) {
    _ = peerAvatars.modify { current in
        var current = current
        current.removeValue(forKey: peerId)
        return current
    }
}

private func updateCachedPeerPhotos(peerId: PeerId, photos: [TelegramPeerPhoto], cachedData: CachedPeerData?) -> [TelegramPeerPhotoHolder] {
    let modified = peerAvatars.modify { value in
        var value = value
        var holders: [TelegramPeerPhotoHolder] = photos.map {
            return TelegramPeerPhotoHolder(value: $0, caption: nil)
        }
        let cachedPhoto = cachedData?.personalPhoto ?? cachedData?.photo
        if let photo = cachedPhoto {
            if holders.firstIndex(where: { $0.value.image.id == photo.id }) == nil {
                let totalCount = holders.first?.value.totalCount ?? 0
                let entry = TelegramPeerPhoto(image: photo, reference: nil, date: 0, index: 0, totalCount: totalCount, messageId: nil)
                holders.insert(TelegramPeerPhotoHolder(value: entry, caption: nil), at: 0)
            }
        }
        value[peerId] = PeerPhotos(photos: holders, time: Date().timeIntervalSince1970 + 5 * 60)
        if value.count > maxCachedPeerPhotos {
            let evicted = value.filter { $0.key != peerId }.sorted(by: { $0.value.time < $1.value.time }).prefix(value.count - maxCachedPeerPhotos)
            for (key, _) in evicted {
                value.removeValue(forKey: key)
            }
        }
        return value
    }
    return modified[peerId]?.photos ?? []
}

public func peerPhotos(context: (any AccountContextProtocol), peerId: PeerId, force: Bool = false) -> Signal<[TelegramPeerPhotoHolder], NoError> {
    let photos = peerAvatars.with { $0[peerId] }
    if let photos = photos, photos.time > Date().timeIntervalSince1970, !force {
        return .single(photos.photos)
    } else {
        let initialPhotos: [TelegramPeerPhotoHolder] = peerAvatars.with { $0[peerId]?.photos } ?? []
        let initialSignal: Signal<[TelegramPeerPhotoHolder], NoError> = .single(initialPhotos)
        let requestSignal = context.engine.peers.requestPeerPhotos(peerId: peerId)
        let cachedDataSignal: Signal<CachedPeerData?, NoError> = getCachedDataView(peerId: peerId, postbox: context.account.postbox) |> take(1)
        let peerSignal: Signal<Peer?, NoError> = getPeerView(peerId: peerId, postbox: context.account.postbox) |> take(1)
        let combined = combineLatest(requestSignal, cachedDataSignal, peerSignal)
        let delayed = combined |> delay(0.4, queue: .concurrentDefaultQueue())
        let updated: Signal<[TelegramPeerPhotoHolder], NoError> = delayed |> map { photos, cachedData, _ -> [TelegramPeerPhotoHolder] in
            return updateCachedPeerPhotos(peerId: peerId, photos: photos, cachedData: cachedData)
        }
        return initialSignal |> then(updated)
    }
}

public func hasCachedPeerPhotos(peerId: PeerId) -> Bool {
    return peerAvatars.with { $0[peerId] != nil }
}
