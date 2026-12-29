import Strings
import TelegramCore

public final class AccountWithInfo: ValueEquatable {
    public let account: Account
    public let peer: EngineRawPeer
    
    public init(account: Account, peer: EngineRawPeer) {
        self.account = account
        self.peer = peer
    }
    
    public func isValueEqual(to rhs: AccountWithInfo) -> Bool {
        let lhs = self
        if lhs.account !== rhs.account {
            return false
        }
        if !lhs.peer.isEqual(rhs.peer) {
            return false
        }
        return true
    }
}
