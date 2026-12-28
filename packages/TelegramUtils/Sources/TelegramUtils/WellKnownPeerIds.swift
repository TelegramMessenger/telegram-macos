import TelegramCore
import RepliesPeerIds

public let verifyCodePeerId = RepliesPeerIds.verificationCodes

public let servicePeerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(777000))

public let prod_repliesPeerId = RepliesPeerIds.production
public let test_repliesPeerId = RepliesPeerIds.testing

public var repliesPeerId: EnginePeer.Id {
    get { RepliesPeerIds.current }
    set { RepliesPeerIds.current = newValue }
}
