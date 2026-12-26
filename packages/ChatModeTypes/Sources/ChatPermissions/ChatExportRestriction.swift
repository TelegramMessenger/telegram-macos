import Postbox
import TelegramCore

public func chatExportIsRestricted(peer: Peer, cachedData: CachedPeerData?) -> Bool {
    return peer is TelegramSecretChat || peer.isCopyProtected(cachedData: cachedData)
}
