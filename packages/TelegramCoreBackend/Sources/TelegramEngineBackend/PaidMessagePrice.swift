import Postbox
import TelegramCore

public func chargedPrice(_ price: StarsAmount?) -> StarsAmount? {
    price.flatMap { $0.value > 0 ? $0 : nil }
}

public func paidMessagePrice(peer: Peer?, cachedData: CachedPeerData?, isSecretChat: Bool) -> StarsAmount? {
    if isSecretChat { return nil }
    if let user = cachedData as? CachedUserData { return chargedPrice(user.sendPaidMessageStars) }
    guard let channel = peer as? TelegramChannel, channel.adminRights == nil, !channel.flags.contains(.isCreator) else { return nil }
    return chargedPrice(channel.sendPaidMessageStars)
}
