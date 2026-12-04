import Foundation
import IdentifiedEquatable
import Postbox
import TelegramCore

public final class AccountWithInfo: ValueEquatable {
    public let account: Account
    public let peer: Peer
    
    public init(account: Account, peer: Peer) {
        self.account = account
        self.peer = peer
    }
    
    public func isValueEqual(to rhs: AccountWithInfo) -> Bool {
        let lhs = self
        if lhs.account !== rhs.account {
            return false
        }
        if !arePeersEqual(lhs.peer, rhs.peer) {
            return false
        }
        return true
    }
}
