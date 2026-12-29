import TelegramCore

public enum ChatWalletSendRecipient {
    case peer(TelegramUser)
    case address(String)
}

public func chatWalletTransferRecipient(chatPeer: EnginePeer?, accountPeerId: EnginePeer.Id, peerAddress: String, normalizeAddress: (String) -> String?) -> ChatWalletSendRecipient? {
    guard let peer = chatPeer, case let .user(user) = peer, user.id.namespace == Namespaces.Peer.CloudUser else {
        return nil
    }
    if user.id.isTelegramNotifications {
        return normalizeAddress(peerAddress).map(ChatWalletSendRecipient.address)
    }
    guard user.id != accountPeerId, !peer.isService, !peer.isDeleted, user.botInfo == nil, !user.flags.contains(.isSupport) else {
        return nil
    }
    return .peer(user)
}
