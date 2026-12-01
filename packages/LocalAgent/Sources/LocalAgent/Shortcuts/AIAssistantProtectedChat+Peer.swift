import Foundation
import Postbox
import TelegramCore

public extension AIAssistantProtectedChat {
    static func isProtected(_ peerId: PeerId) -> Bool {
        if peerId.namespace == Namespaces.Peer.SecretChat {
            return true
        }
        return peerId.namespace == Namespaces.Peer.CloudUser && peerId.id._internalGetInt64Value() == TelegramAgentEnvironment.serviceUserId
    }

    init?(peerId: PeerId, title: String) {
        guard AIAssistantProtectedChat.isProtected(peerId) else {
            return nil
        }
        self.init(title: title)
    }
}
