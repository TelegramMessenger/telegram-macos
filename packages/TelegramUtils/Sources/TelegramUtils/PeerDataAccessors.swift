import Postbox
import SwiftSignalKit
import TelegramCore

private extension CachedPeerProfilePhoto {
    var knownImage: TelegramMediaImage? {
        if case let .known(image) = self { return image }
        return nil
    }
}

public extension CachedPeerData {
    var photo: TelegramMediaImage? {
        switch self {
        case let data as CachedUserData: return data.photo.knownImage
        case let data as CachedChannelData: return data.photo
        case let data as CachedGroupData: return data.photo
        default: return nil
        }
    }
    var personalPhoto: TelegramMediaImage? { (self as? CachedUserData)?.personalPhoto.knownImage }
    var fallbackPhoto: TelegramMediaImage? { (self as? CachedUserData)?.fallbackPhoto.knownImage }
}

public extension Peer {
    var username: String? { addressName }
}

public extension TelegramUser {
    func canBeDirectRecipient(accountPeerId: PeerId) -> Bool {
        !isDeleted && botInfo == nil && !isServicePeer(self) && id != accountPeerId
    }
}

public func combinedPeers(_ first: Signal<[Peer], NoError>, _ second: Signal<[Peer], NoError>) -> Signal<[Peer], NoError> {
    combineLatest(first, second) |> map { uniquePeers(from: $0 + $1) } |> distinctUntilChanged(isEqual: arePeerArraysEqual)
}

public func getPeerView(peerId: PeerId, postbox: Postbox) -> Signal<Peer?, NoError> {
    postbox.combinedView(keys: [.basicPeer(peerId)]) |> map { ($0.views[.basicPeer(peerId)] as? BasicPeerView)?.peer }
}

public func getCachedDataView(peerId: PeerId, postbox: Postbox) -> Signal<CachedPeerData?, NoError> {
    postbox.combinedView(keys: [.cachedPeerData(peerId: peerId)]) |> map { ($0.views[.cachedPeerData(peerId: peerId)] as? CachedPeerDataView)?.cachedPeerData }
}
