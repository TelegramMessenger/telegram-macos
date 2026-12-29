import Foundation
import SwiftSignalKit
import TelegramContext
import TelegramCore

private struct PeerPhotos {
    let photos: [TelegramPeerPhoto]
    let time: TimeInterval
}

private struct PeerPhotosKey: Hashable {
    let account: AccountRecordId, peerId: EnginePeer.Id
}

private let peerAvatars: Atomic<[PeerPhotosKey: PeerPhotos]> = Atomic(value: [:])
private let maxCachedPeerPhotos = 200

public func cachedPeerPhotos(account: AccountRecordId, peerId: EnginePeer.Id) -> [TelegramPeerPhoto]? {
    peerAvatars.with { $0[PeerPhotosKey(account: account, peerId: peerId)]?.photos }
}

public func resetPeerPhotos(account: AccountRecordId, peerId: EnginePeer.Id) {
    _ = peerAvatars.modify { $0.filter { $0.key != PeerPhotosKey(account: account, peerId: peerId) } }
}

func updateCachedPeerPhotos(account: AccountRecordId, peerId: EnginePeer.Id, photos: [TelegramPeerPhoto], cachedData: EngineCachedPeerData?) -> [TelegramPeerPhoto] {
    var photos = photos
    if let photo = cachedData?.personalPhoto ?? cachedData?.photo, !photos.contains(where: { $0.image.id == photo.id }) {
        photos.insert(TelegramPeerPhoto(image: photo, reference: nil, date: 0, index: 0, totalCount: photos.first?.totalCount ?? 0, messageId: nil), at: 0)
    }
    let key = PeerPhotosKey(account: account, peerId: peerId)
    _ = peerAvatars.modify { [photos] value in
        var value = value
        value[key] = PeerPhotos(photos: photos, time: Date().timeIntervalSince1970 + 5 * 60)
        if value.count > maxCachedPeerPhotos, let oldest = value.filter({ $0.key != key }).min(by: { $0.value.time < $1.value.time }) {
            value.removeValue(forKey: oldest.key)
        }
        return value
    }
    return photos
}

public func peerPhotos(context: any AccountContextProtocol, peerId: EnginePeer.Id, force: Bool = false) -> Signal<[TelegramPeerPhoto], NoError> {
    let account = context.account.id, cached = peerAvatars.with { $0[PeerPhotosKey(account: account, peerId: peerId)] }
    let initial = Signal<[TelegramPeerPhoto], NoError>.single(cached?.photos ?? [])
    if !force, let cached, cached.time > Date().timeIntervalSince1970 { return initial }
    let updated = combineLatest(
        context.engine.peers.requestPeerPhotos(peerId: peerId) |> `catch` { _ in .single(cached?.photos ?? []) },
        context.engine.data.get(TelegramEngine.EngineData.Item.Peer.CachedData(id: peerId))
    ) |> delay(0.4, queue: .concurrentDefaultQueue()) |> map { photos, cachedData in
        updateCachedPeerPhotos(account: account, peerId: peerId, photos: photos, cachedData: cachedData)
    }
    return initial |> then(updated)
}
