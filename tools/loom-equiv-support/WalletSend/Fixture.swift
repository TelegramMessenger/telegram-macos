import Foundation
import LoomCore

typealias EnginePeer = Int
typealias WalletGaslessInfo = Bool

enum WalletContext {
    struct WalletInfo: Equatable {
        let address: String
        let publicKey: String
    }

    enum Phase: Equatable { case wallet(WalletInfo), empty }
    enum FiatCurrency { case usd
        var code: String { "USD" }
    }
    enum TransferFeeComment: Equatable { case encrypted, plainText(byteCount: Int), none }
    enum WalletError: Error { case previewFailed }
    struct ResolvedTransferRecipient: Equatable { let address: String }

    static func isSelfTransfer(recipient: String, walletAddress: String?) -> Bool {
        recipient == walletAddress
    }

    static func isGaslessEligible(amount: Int64, gaslessInfo: WalletGaslessInfo?, minimumAmount: Int64) -> Bool {
        gaslessInfo == true
    }
}

func walletFiatFractionDigits(_ currency: WalletContext.FiatCurrency) -> Int { 2 }

enum WalletSendLoomLibrary {
    static func themeKey() -> String { "light" }
}

public func sendRecord(peer: Bool = true, sending: Bool = false, amount: Int64 = 1_000_000_000,
                       balance: Int64? = 2_000_000_000, fiat: Bool = false, rate: Double? = 5,
                       resolved: Bool = true, resolving: Bool = false, loading: Bool = false,
                       restoring: Bool = false, wallet: Bool = true, gasless: Bool? = false,
                       selfTransfer: Bool = false, estimated: Bool = true, stale: Bool = false,
                       fee: Int64? = 123_456, comment: String? = nil, name: String? = nil) -> Value {
    var state = WalletSendState()
    state.selectedPeer = peer ? 1 : nil
    state.isSending = sending
    state.amount = amount
    state.balance = balance
    state.mode = fiat ? .fiat : .gram
    state.rate = rate
    state.walletPhase = wallet ? .wallet(.init(address: "wallet", publicKey: "public")) : .empty
    state.walletAddress = "wallet"
    state.resolved = resolved ? .init(address: selfTransfer ? "wallet" : "recipient") : nil
    state.isResolving = resolving
    state.isLoading = loading
    state.isResolvingSigningAccess = restoring
    state.gaslessInfo = gasless
    state.comment = comment
    if estimated, let request = walletSendFeeRequest(state) {
        let previous = WalletSendFeeRequest(walletAddress: "wallet", walletPublicKey: "public", address: "previous", comment: .none)
        state.feeEstimate = WalletSendFeeEstimate(request: stale ? previous : request, fee: fee)
    }
    let recipient: Value = name.map {
        .record(["label": .string($0), "nameSpans": .list([.record(["text": .string($0)])]),
                 "nameW": 144, "nameH": 18, "height": 60, "hasPeer": .bool(peer),
                 "canInfo": .bool(resolved), "canOpenPeer": .bool(peer && !sending && !restoring)])
    } ?? .null
    return WalletSendLoomLibrary.record(state, presentationRevision: 0, buttonRevision: 0, ratePill: .record(["shown": false]),
                                        recipient: recipient, recipientHeight: name == nil ? .null : .int(60))
}
