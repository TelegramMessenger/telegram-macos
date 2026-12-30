import SwiftSignalKit
import TelegramCore

private extension CachedPeerProfilePhoto {
    var knownImage: TelegramMediaImage? {
        if case let .known(image) = self { return image }
        return nil
    }
}

public extension EngineCachedPeerData {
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

public extension TelegramMediaImageRepresentation {
    var profilePhotoId: Int64? { (resource as? CloudPeerPhotoSizeMediaResource)?.photoId }
}

public extension EngineRawPeer {
    var username: String? { addressName }
}

public extension TelegramUser {
    func canBeDirectRecipient(accountPeerId: EnginePeer.Id) -> Bool {
        !isDeleted && botInfo == nil && !isServicePeer(self) && id != accountPeerId
    }
}

public func combinedPeers(_ first: Signal<[EngineRawPeer], NoError>, _ second: Signal<[EngineRawPeer], NoError>) -> Signal<[EngineRawPeer], NoError> {
    combineLatest(first, second) |> map { uniquePeers(from: $0 + $1) } |> distinctUntilChanged(isEqual: { $0.count == $1.count && zip($0, $1).allSatisfy { $0.isEqual($1) } })
}
