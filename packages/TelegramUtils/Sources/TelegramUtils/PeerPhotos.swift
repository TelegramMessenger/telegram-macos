import Foundation
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore

private struct PeerPhotos {
    let photos: [TelegramPeerPhoto]
    let time: TimeInterval
}

private let peerAvatars: Atomic<[PeerId: PeerPhotos]> = Atomic(value: [:])
private let maxCachedPeerPhotos = 200

public func syncPeerPhotos(peerId: PeerId) -> [TelegramPeerPhoto] {
    peerAvatars.with { $0[peerId]?.photos ?? [] }
}

public func resetPeerPhotos(peerId: PeerId) {
    _ = peerAvatars.modify { current in
        var current = current
        current.removeValue(forKey: peerId)
        return current
    }
}

private func updateCachedPeerPhotos(peerId: PeerId, photos: [TelegramPeerPhoto], cachedData: CachedPeerData?) -> [TelegramPeerPhoto] {
    peerAvatars.modify { value in
        var value = value
        var photos = photos
        if let photo = cachedData?.personalPhoto ?? cachedData?.photo, !photos.contains(where: { $0.image.id == photo.id }) {
            photos.insert(TelegramPeerPhoto(image: photo, reference: nil, date: 0, index: 0, totalCount: photos.first?.totalCount ?? 0, messageId: nil), at: 0)
        }
        value[peerId] = PeerPhotos(photos: photos, time: Date().timeIntervalSince1970 + 5 * 60)
        if value.count > maxCachedPeerPhotos,
           let oldest = value.filter({ $0.key != peerId }).min(by: { $0.value.time < $1.value.time }) {
            value.removeValue(forKey: oldest.key)
        }
        return value
    }[peerId]?.photos ?? []
}

public func peerPhotos(context: any AccountContextProtocol, peerId: PeerId, force: Bool = false) -> Signal<[TelegramPeerPhoto], NoError> {
    let cached = peerAvatars.with { $0[peerId] }
    let initial = Signal<[TelegramPeerPhoto], NoError>.single(cached?.photos ?? [])
    if !force, let cached, cached.time > Date().timeIntervalSince1970 { return initial }
    let updated = combineLatest(
        context.engine.peers.requestPeerPhotos(peerId: peerId),
        getCachedDataView(peerId: peerId, postbox: context.account.postbox) |> take(1)
    ) |> delay(0.4, queue: .concurrentDefaultQueue()) |> map { photos, cachedData in
        updateCachedPeerPhotos(peerId: peerId, photos: photos, cachedData: cachedData)
    }
    return initial |> then(updated)
}

public func hasCachedPeerPhotos(peerId: PeerId) -> Bool {
    peerAvatars.with { $0[peerId] != nil }
}
