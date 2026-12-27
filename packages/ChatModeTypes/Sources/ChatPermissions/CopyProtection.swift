import Postbox
import SwiftSignalKit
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

public extension Postbox {
    func isCopyProtected(_ media: AnyMediaReference) -> Signal<Bool, NoError> {
        guard case let .message(message, _) = media, let id = message.id else { return .single(false) }
        return transaction { transaction in
            transaction.getMessage(id)?.isCopyProtected() == true || transaction.getPeer(id.peerId)?.isCopyProtected(cachedData: transaction.getPeerCachedData(peerId: id.peerId)) == true
        }
    }
}

public extension TelegramEngine {
    func copyProtectedChats(_ ids: Set<PeerId>) -> Signal<Set<PeerId>, NoError> {
        let users = ids.filter { $0.namespace == Namespaces.Peer.CloudUser }
        guard !users.isEmpty else { return .single([]) }
        return account.postbox.transaction { transaction in
            users.filter { transaction.getPeer($0)?.isCopyProtected(cachedData: transaction.getPeerCachedData(peerId: $0)) == true }
        }
    }

    func markingCopyProtected(_ messages: [Message]) -> Signal<[Message], NoError> {
        copyProtectedChats(Set(messages.map(\.id.peerId))) |> map { chats in
            messages.map { chats.contains($0.id.peerId) || $0.containsSecretMedia ? $0.withUpdatedFlags($0.flags.union(.CopyProtected)) : $0 }
        }
    }
}
