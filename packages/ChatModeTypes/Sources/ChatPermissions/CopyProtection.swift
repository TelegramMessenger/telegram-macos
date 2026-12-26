import Postbox
import TelegramCore

public extension Peer {
    func isCopyProtected(cachedData: CachedPeerData?) -> Bool {
        if self.isCopyProtectionEnabled {
            return true
        }
        if self is TelegramUser || self is TelegramSecretChat, let cachedData = cachedData as? CachedUserData {
            return cachedData.flags.contains(.copyProtectionEnabled) || cachedData.flags.contains(.myCopyProtectionEnabled)
        }
        return false
    }
}

public extension Message {
    func isCopyProtected(cachedData: CachedPeerData?, peer: Peer? = nil) -> Bool {
        if self.isCopyProtected() {
            return true
        }
        return (peer ?? self.peers[self.id.peerId])?.isCopyProtected(cachedData: cachedData) == true
    }
}
