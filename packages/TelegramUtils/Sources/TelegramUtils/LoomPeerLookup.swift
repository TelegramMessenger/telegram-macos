import Postbox

public protocol LoomPeerLookup: AnyObject {
    func peer(_ peerId: PeerId) -> Peer?
}
