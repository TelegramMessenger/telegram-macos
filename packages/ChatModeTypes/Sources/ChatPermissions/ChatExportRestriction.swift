import TelegramCore

public func chatExportIsRestricted(peer: EngineRawPeer, cachedData: EngineCachedPeerData?) -> Bool {
    return peer is TelegramSecretChat || peer.isCopyProtected(cachedData: cachedData)
}
