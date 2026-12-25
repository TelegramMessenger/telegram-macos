import WalletContext
import WalletRules

public func walletTransactionHashMatches(_ lhs: String?, _ rhs: String?) -> Bool {
    return walletTransactionHashesMatch(lhs, rhs)
}

@available(macOS 10.15, *)
extension WalletContext.Transaction {
    var externalMessageHash: String? {
        return serverTransactionMessageHash(id: self.id)
    }
}
