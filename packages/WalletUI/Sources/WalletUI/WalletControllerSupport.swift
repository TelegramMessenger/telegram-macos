import TelegramUtils
import TelegramCore
import Postbox
import WalletContext
import FeatureNavigation
import LoomCore
@available(macOS 10.15, *)
struct WalletHomeState: Equatable {
    var walletState: WalletContext.State?
    var accountName: String = ""
    var isResolvingSigningAccess: Bool = false
    var pendingControl: String = ""
    var hiddenChats: FeatureHiddenChatsVisibility = .unfiltered

}

@available(macOS 10.15, *)
func walletTransactionHidingPeer(_ transaction: WalletContext.Transaction, visibility: FeatureHiddenChatsVisibility) -> WalletContext.Transaction {
    guard let peer = transaction.peer.peer, !visibility.allowsActivity(from: peer.id) else {
        return transaction
    }
    return WalletContext.Transaction(id: transaction.id, presentationId: transaction.presentationId, transactionHash: transaction.transactionHash, logicalTime: transaction.logicalTime, timestamp: transaction.timestamp, direction: transaction.direction, amount: transaction.amount, fee: transaction.fee, gasless: transaction.gasless, peer: .address(transaction.peer.address ?? "", domain: nil), comment: transaction.comment, commentEncrypted: transaction.commentEncrypted, currency: transaction.currency, collectible: transaction.collectible, status: transaction.status, kind: transaction.kind, onchainGiftAction: transaction.onchainGiftAction, stakingAction: transaction.stakingAction)
}

@available(macOS 10.15, *)
func walletFiatRates(_ walletState: WalletContext.State) -> Value {
    func entry(_ rate: Double, _ symbol: String) -> Value {
        .record(["rate": .double(rate), "symbol": .string(symbol)])
    }
    return .record([
        "selected": walletState.fiat.selectedRate.map { entry($0.unitsPerGram, walletState.fiat.selectedCurrency.symbol) } ?? .null,
        "usd": walletState.fiat.rates.currentValue?[.usd].map { entry($0.unitsPerGram, WalletContext.FiatCurrency.usd.symbol) } ?? .null,
    ])
}

@available(macOS 10.15, *)
public enum WalletTonConnectSubject: Equatable {
    case connection(WalletContext.TonConnectRequest)
    case operation(WalletContext.TonConnectOperationRequest)

    var applicationName: String {
        switch self {
        case let .connection(request): return request.applicationName
        case let .operation(request): return request.applicationName
        }
    }

    var domain: String {
        switch self {
        case let .connection(request): return request.domain
        case let .operation(request): return request.domain
        }
    }

    var icon: WalletTonConnectIcon? {
        switch self {
        case let .connection(request): return request.icon
        case let .operation(request): return request.icon
        }
    }
}

@available(macOS 10.15, *)
func walletCardSaveErrorCode(_ error: WalletCardUpdateError) -> String {
    switch error {
    case .limitExceeded, .floodWait: return "limit"
    case .backgroundNotAllowed: return "backgroundNotAllowed"
    case .savedInProfile: return "savedInProfile"
    case .invalidSticker, .notOwned, .duplicate, .invalidAddress, .invalidNft: return "invalid"
    case .unavailable, .generic: return "generic"
    }
}
