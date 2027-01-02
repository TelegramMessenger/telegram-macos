import ChatCore
import TelegramCore
import TelegramUtils
import WalletContext
import WalletRules

@available(macOS 10.15, *)
public enum WalletTransactionSubject {
    case transaction(WalletContext.Transaction)
    case preview(address: String, amount: Int64, sendAll: Bool, comment: String?, initialFee: Int64?)
    case collectiblePreview(address: String, recipientPeer: EnginePeer? = nil, collectible: WalletContext.Collectible)

    public init(walletContext: WalletContext, transfer data: ChatServicePayloads.WalletTransferData, timestamp: Int32) {
        let isLogicalTimeId = !data.transactionId.isEmpty && data.transactionId.allSatisfy(\.isNumber)
        let pendingPresentationId = data.operationId.map { "pending:\($0)" }
        let pendingTransactionId = data.pendingTransactionId.flatMap { $0.isEmpty ? nil : $0 }
        if let current = walletContext.stateValue.transactions.items.first(where: { candidate in
            if let pendingPresentationId, candidate.presentationId == pendingPresentationId {
                return true
            }
            if let pendingTransactionId, walletTransactionHashesMatch(candidate.transactionHash, pendingTransactionId) {
                return true
            }
            guard !data.transactionId.isEmpty else {
                return false
            }
            return candidate.id == data.transactionId || walletTransactionHashesMatch(candidate.transactionHash, data.transactionId) || (isLogicalTimeId && candidate.logicalTime == data.transactionId)
        }) {
            self = .transaction(current)
            return
        }
        let peer: WalletContext.Transaction.Peer
        if let enginePeer = data.peer, enginePeer.id.namespace == Namespaces.Peer.CloudUser, !enginePeer.id.isTelegramNotifications {
            peer = .user(enginePeer, address: data.peerAddress, domain: nil)
        } else if !data.peerAddress.isEmpty {
            peer = .address(data.peerAddress, domain: nil)
        } else {
            peer = .unsupported
        }
        let pendingId = data.isIncoming ? nil : pendingPresentationId
        let logicalTime = data.transactionId.split(separator: ":", maxSplits: 1).first.map(String.init) ?? data.transactionId
        self = .transaction(.init(
            id: pendingId ?? data.transactionId,
            logicalTime: pendingId == nil ? logicalTime : "0",
            timestamp: timestamp,
            direction: data.isIncoming ? .incoming : .outgoing,
            amount: pendingId == nil ? data.amount : -data.amount,
            fee: 0,
            peer: peer,
            comment: data.comment,
            commentEncrypted: data.commentEncrypted,
            status: pendingId == nil ? .completed : .pending
        ))
    }
}

public enum WalletTransactionOrigin {
    case wallet
    case chat
}
