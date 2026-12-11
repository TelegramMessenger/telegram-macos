import Foundation
import Postbox
import TelegramCore
import RepliesPeerIds

public let verifyCodePeerId = PeerId.init(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(489000))

public let servicePeerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(777000))

public let prod_repliesPeerId = RepliesPeerIds.production
public let test_repliesPeerId = RepliesPeerIds.testing

public var repliesPeerId: PeerId {
    get { RepliesPeerIds.current }
    set { RepliesPeerIds.current = newValue }
}
