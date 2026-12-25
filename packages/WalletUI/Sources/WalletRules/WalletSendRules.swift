import Foundation

package enum WalletSendAmountSource: Equatable {
    case manual
    case transferLink
}

package struct WalletSendLinkedPeer<Peer: Equatable>: Equatable {
    package let address: String
    package let peer: Peer

    package init(address: String, peer: Peer) {
        self.address = address
        self.peer = peer
    }
}

package struct WalletSendSender: Equatable {
    package let address: String
    package let publicKey: String

    package init(address: String, publicKey: String) {
        self.address = address
        self.publicKey = publicKey
    }
}

package enum WalletSendFeeComment: Equatable {
    case none
    case plainText(byteCount: Int)
    case encrypted
}

package struct WalletSendFeeRequest: Equatable {
    package let walletAddress: String
    package let walletPublicKey: String
    package let address: String
    package let comment: WalletSendFeeComment
}

package struct WalletSendFeeEstimate<Failure: Error & Equatable>: Equatable {
    package let request: WalletSendFeeRequest
    package let fee: Int64?
    package let error: Failure?

    package init(request: WalletSendFeeRequest, fee: Int64?, error: Failure? = nil) {
        self.request = request
        self.fee = fee
        self.error = error
    }
}

package enum WalletSendFeeReadiness<Failure: Error & Equatable>: Equatable {
    case estimating
    case ready(Int64)
    case failed(Failure)
    case changed
}

package protocol WalletSendDraft {
    associatedtype Peer: Equatable
    associatedtype Failure: Error & Equatable

    var amount: Int64 { get }
    var amountSource: WalletSendAmountSource { get }
    var balance: Int64? { get }
    var comment: String? { get }
    var isCommentPublic: Bool { get }
    var isPeerMode: Bool { get }
    var isLoading: Bool { get }
    var isResolving: Bool { get }
    var isResolvingSigningAccess: Bool { get set }
    var isSending: Bool { get }
    var sender: WalletSendSender? { get }
    var recipientAddress: String? { get }
    var linkedPeer: WalletSendLinkedPeer<Peer>? { get }
    var feeEstimate: WalletSendFeeEstimate<Failure>? { get }
    var isSelfTransfer: Bool { get }

    func quotaCoversFees(amount: Int64) -> Bool
}

package func walletSendLinkedPeer<Draft: WalletSendDraft>(_ state: Draft) -> Draft.Peer? {
    guard !state.isPeerMode, !state.isResolving, let address = state.recipientAddress, let linkedPeer = state.linkedPeer, linkedPeer.address == address else {
        return nil
    }
    return linkedPeer.peer
}

package func walletSendCanOpenRecipientChat(_ state: some WalletSendDraft) -> Bool {
    return !state.isSending && !state.isResolvingSigningAccess
}

package func walletSendFeesAreCovered(_ state: some WalletSendDraft, amount: Int64) -> Bool {
    return !state.isSelfTransfer && state.quotaCoversFees(amount: amount)
}

package func walletShouldSendAll(_ state: some WalletSendDraft) -> Bool {
    guard state.amountSource == .manual, state.amount > 0, let balance = state.balance else {
        return false
    }
    return state.amount == balance && !walletSendFeesAreCovered(state, amount: state.amount)
}

package func walletSendFeeRequest(_ state: some WalletSendDraft) -> WalletSendFeeRequest? {
    guard let sender = state.sender, let address = state.recipientAddress, !address.isEmpty else {
        return nil
    }
    let comment: WalletSendFeeComment
    if let text = walletTransactionComment(state.comment) {
        comment = state.isPeerMode && !state.isCommentPublic ? .encrypted : .plainText(byteCount: text.utf8.count)
    } else {
        comment = .none
    }
    return WalletSendFeeRequest(walletAddress: sender.address, walletPublicKey: sender.publicKey, address: address, comment: comment)
}

package func walletSendFeeReadiness<Draft: WalletSendDraft>(_ state: Draft, request: WalletSendFeeRequest, unknownFailure: Draft.Failure) -> WalletSendFeeReadiness<Draft.Failure> {
    guard walletSendFeeRequest(state) == request else {
        return .changed
    }
    guard let estimate = state.feeEstimate, estimate.request == request else {
        return .estimating
    }
    if let fee = estimate.fee {
        return .ready(fee)
    }
    return .failed(estimate.error ?? unknownFailure)
}

package func walletSendInitialFee(_ state: some WalletSendDraft) -> Int64? {
    guard let request = walletSendFeeRequest(state), let estimate = state.feeEstimate, estimate.request == request else {
        return nil
    }
    return estimate.fee
}

package func walletSendRecipientIsLoading(_ state: some WalletSendDraft) -> Bool {
    return state.isPeerMode && state.recipientAddress == nil && state.isResolving
}

package func walletSendStateForRestoreRetry<Draft: WalletSendDraft>(_ state: Draft) -> Draft {
    var state = state
    state.isResolvingSigningAccess = false
    return state
}

package func walletCanSend(_ state: some WalletSendDraft) -> Bool {
    guard state.amount > 0, !state.isResolvingSigningAccess, !state.isSending else {
        return false
    }
    guard !state.isLoading, let balance = state.balance, state.amount <= balance else {
        return false
    }
    return state.recipientAddress != nil
}

package func walletCollectibleGiftSlug(name: String) -> String? {
    guard let hash = name.lastIndex(of: "#") else {
        return nil
    }
    let title = name[..<hash].filter { $0.isLetter || $0.isNumber }
    let number = name[name.index(after: hash)...].trimmingCharacters(in: .whitespacesAndNewlines)
    guard !title.isEmpty, !number.isEmpty, number.allSatisfy(\.isNumber) else {
        return nil
    }
    return String(title) + "-" + number
}

package func walletTransactionComment(_ value: String?) -> String? {
    guard var value = value else {
        return nil
    }
    value = value.trimmingCharacters(in: .whitespacesAndNewlines)
    return value.isEmpty ? nil : value
}
