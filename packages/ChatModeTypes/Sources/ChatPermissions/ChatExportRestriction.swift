import Postbox
import TelegramCore

public func chatExportIsRestricted(peer: Peer, cachedData: CachedPeerData?) -> Bool {
    if peer is TelegramSecretChat || peer.isCopyProtectionEnabled {
        return true
    }
    if let cachedData = cachedData as? CachedUserData {
        return cachedData.flags.contains(.copyProtectionEnabled) || cachedData.flags.contains(.myCopyProtectionEnabled)
    }
    return false
}
