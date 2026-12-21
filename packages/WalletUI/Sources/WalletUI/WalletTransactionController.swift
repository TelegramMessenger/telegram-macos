import TelegramCore
import WalletContext

@available(macOS 10.15, *)
public enum WalletTransactionSubject {
    case transaction(WalletContext.Transaction)
    case preview(address: String, amount: Int64, sendAll: Bool, comment: String?, initialFee: Int64?)
    case collectiblePreview(address: String, recipientPeer: EnginePeer? = nil, collectible: WalletContext.Collectible)
}

public enum WalletTransactionOrigin {
    case wallet
    case chat
}
