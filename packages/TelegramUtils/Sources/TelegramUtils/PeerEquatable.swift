import IdentifiedEquatable
import Foundation
import TelegramCore
import Postbox

public struct PeerEquatable: ValueEquatable {
    public let peer: Peer
    
    public var peerId: PeerId {
        return peer.id
    }
    public var id: PeerId {
        return peer.id
    }
    public init(peer: Peer) {
        self.peer = peer
    }
    public init(_ peer: Peer) {
        self.peer = peer
    }
    public init?(_ peer: Peer?) {
        if let peer = peer {
            self.peer = peer
        } else {
            return nil
        }
    }
    public func isValueEqual(to rhs: PeerEquatable) -> Bool {
        let lhs = self
        return lhs.peer.isEqual(rhs.peer)
    }
}
