import TelegramContext
import TelegramUtils
import Localization
import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import WalletContext
import HiddenChats

enum WalletMainTab: Equatable {
    case transactions
    case collectibles
}

@available(macOS 10.15, *)
struct WalletHomeState: Equatable {
    var walletState: WalletContext.State?
    var accountName: String = ""
    var selectedTab: WalletMainTab = .transactions
    var hasTwoStepAuth: Bool? = nil
    var isResolvingSigningAccess: Bool = false
    var suppressedCollectibleAddresses: Set<String> = []
    var suppressedCollectiblesWalletAddress: String? = nil
    var hasConnectedApps: Bool = false
    var existingWaltBalance: WalletExistingBalance? = nil
    var availableEarnings: Int64? = nil
    var previousWalletsBalance: Int64 = 0
    var transferMinimumAmount: Int64 = 0
    var gaslessDailyTransfers: Int32 = WalletConfiguration.defaultValue.transferGaslessDailyLimit
    var continuousTransactionLoading = false
    var pendingTransferAnimations: [String: WalletPendingTransferAnimation] = [:]
    var hiddenChats: HiddenChatsVisibility = .unfiltered

    mutating func updateSuppressedCollectibles(previous: WalletContext.CollectiblesState?) {
        switch walletState?.phase {
        case let .wallet(info):
            if let currentAddress = suppressedCollectiblesWalletAddress, currentAddress != info.address {
                suppressedCollectibleAddresses.removeAll()
                continuousTransactionLoading = false
            }
            suppressedCollectiblesWalletAddress = info.address
            if let previous, let collectibles = walletState?.collectibles,
               previous.generation == collectibles.generation,
               previous.isRefreshing || previous.isLoadingMore,
               !collectibles.isRefreshing, !collectibles.isLoadingMore,
               collectibles.error == nil, collectibles.nextOffset == nil {
                suppressedCollectibleAddresses.formIntersection(collectibles.items.map(\.address))
            }
        case .restoring, .none:
            break
        case .creating, .empty, .failed:
            suppressedCollectibleAddresses.removeAll()
            suppressedCollectiblesWalletAddress = nil
            continuousTransactionLoading = false
        }
    }
}

@available(macOS 10.15, *)
func walletTransactionHidingPeer(_ transaction: WalletContext.Transaction, visibility: HiddenChatsVisibility) -> WalletContext.Transaction {
    guard let peer = transaction.peer.peer, !visibility.allowsActivity(from: peer.id) else {
        return transaction
    }
    return WalletContext.Transaction(id: transaction.id, presentationId: transaction.presentationId, transactionHash: transaction.transactionHash, logicalTime: transaction.logicalTime, timestamp: transaction.timestamp, direction: transaction.direction, amount: transaction.amount, fee: transaction.fee, gasless: transaction.gasless, peer: .address(transaction.peer.address ?? "", domain: nil), comment: transaction.comment, commentEncrypted: transaction.commentEncrypted, currency: transaction.currency, collectible: transaction.collectible, status: transaction.status, kind: transaction.kind, onchainGiftAction: transaction.onchainGiftAction)
}

@available(macOS 10.15, *)
func walletShowsTransferAnimation(_ transaction: WalletContext.Transaction) -> Bool {
    return transaction.status == .pending && transaction.currency == .ton && transaction.direction == .outgoing
        && transaction.kind != .deployContract && transaction.kind != .keyChange
        && transaction.isVisibleInWalletHistory
}

enum WalletPendingTransferObservation: Equatable {
    case remove
    case keep(isPending: Bool)
}

@available(macOS 10.15, *)
func walletObservePendingTransfer(_ transaction: WalletContext.Transaction?, isFlying: Bool, isVisible: Bool) -> WalletPendingTransferObservation {
    guard let transaction, transaction.status != .failed else {
        return .remove
    }
    let isPending = transaction.status == .pending
    if !isPending && !isFlying && !isVisible {
        return .remove
    }
    return .keep(isPending: isPending)
}

@available(macOS 10.15, *)
func walletAcceptsTransferAnimation(_ transaction: WalletContext.Transaction?, sourceWindowMissing: Bool) -> Bool {
    guard let transaction, transaction.status != .failed, transaction.isVisibleInWalletHistory else {
        return false
    }
    return !sourceWindowMissing
}

private let walletTermsOfServiceUrl = "https://telegram.org/tos"
let walletTermsText = L.wallet.controllerTermsAgreement(walletTermsOfServiceUrl)

enum WalletHomeBanner: String {
    case walt
    case earnings
    case previousWallets
}

@available(macOS 10.15, *)
func walletHomeBanners(_ state: WalletHomeState) -> [WalletHomeBanner] {
    var banners: [WalletHomeBanner] = []
    if state.existingWaltBalance?.hasBalance == true {
        banners.append(.walt)
    }
    if let earnings = state.availableEarnings, earnings >= 10_000_000_000 {
        banners.append(.earnings)
    }
    if state.previousWalletsBalance > 0 {
        banners.append(.previousWallets)
    }
    return banners
}
@available(macOS 10.15, *)
func walletDisplayBalance(_ walletState: WalletContext.State) -> Int64? {
    guard let balance = walletState.balance.currentValue else {
        return nil
    }
    return balance.magnitude < 1_000_000 ? 0 : balance
}

@available(macOS 10.15, *)
func walletFiatText(_ walletState: WalletContext.State) -> String? {
    return walletFiatText(walletState, balance: walletState.balance.currentValue)
}

@available(macOS 10.15, *)
func walletFiatText(_ walletState: WalletContext.State, balance: Int64?) -> String? {
    guard let balance else {
        return nil
    }
    let maxDecimalPositions = balance == 0 ? 0 : 2
    if let rate = walletState.fiat.selectedRate {
        return formatTonFiatValue(balance, rate: rate.unitsPerGram, currencySymbol: walletState.fiat.selectedCurrency.symbol, maxDecimalPositions: maxDecimalPositions)
    }
    if let usdRate = walletState.fiat.rates.currentValue?[.usd] {
        return formatTonFiatValue(balance, rate: usdRate.unitsPerGram, currencySymbol: WalletContext.FiatCurrency.usd.symbol, maxDecimalPositions: maxDecimalPositions)
    }
    return nil
}

@available(macOS 10.15, *)
public enum WalletTonConnectSubject: Equatable {
    case connection(WalletContext.TonConnectRequest)
    case operation(WalletContext.TonConnectOperationRequest)

    var id: String {
        switch self {
        case let .connection(request): return request.id
        case let .operation(request): return request.id
        }
    }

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

enum WalletTransferPreviewIconKind {
    case transfer
    case incoming
    case outgoing
    case contract
}

@available(macOS 10.15, *)
func walletTransferPreviewIcon(_ kind: WalletTransferPreviewIconKind) -> CGImage? {
    let size = NSMakeSize(40, 40)
    let colors: [NSColor]
    let symbol: CGImage?
    let symbolInset: CGFloat
    switch kind {
    case .incoming:
        return walletTransactionAvatarImage(direction: .incoming)
    case .outgoing:
        return walletTransactionAvatarImage(direction: .outgoing)
    case .transfer:
        colors = [NSColor(rgb: 0x2a9ef1), NSColor(rgb: 0x72d5fd)]
        symbolInset = 3
        symbol = walletGramIcon(size.width - symbolInset * 2)
    case .contract:
        colors = [NSColor(rgb: 0x9aa0ac), NSColor(rgb: 0xb8bdc7)]
        symbol = NSImage(named: "Wallet_TransactionContract")?.precomposed(.white)
        symbolInset = 7
    }
    return generateImage(size, contextGenerator: { size, ctx in
        ctx.clear(size.bounds)
        ctx.saveGState()
        ctx.addEllipse(in: size.bounds)
        ctx.clip()
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors.map(\.cgColor) as CFArray, locations: [0.0, 1.0]) {
            ctx.drawLinearGradient(gradient, start: .zero, end: NSMakePoint(0, size.height), options: [])
        }
        if let symbol {
            let symbolSize = symbol.systemSize.aspectFitted(size.bounds.insetBy(dx: symbolInset, dy: symbolInset).size)
            ctx.draw(symbol, in: size.bounds.focus(symbolSize))
        }
        ctx.restoreGState()
    })
}

@available(macOS 10.15, *)
func walletTransferPreviewRowContent(_ item: WalletTransferPresentation.PreviewItem, fallbackDestination: String? = nil) -> (title: String, subtitle: String?, icon: WalletTransferPreviewIconKind) {
    var title: String
    var subtitle: String?
    let icon: WalletTransferPreviewIconKind
    let shortAddress = item.address.map(walletTransferShortAddress)
    switch item.kind {
    case .transfer:
        switch item.direction {
        case .outgoing:
            title = shortAddress ?? walletTransferShortAddress(fallbackDestination ?? "")
            subtitle = L.wallet.controllerWithdrawal
            icon = .outgoing
        case .incoming:
            title = shortAddress ?? L.wallet.controllerTransfer
            subtitle = L.wallet.controllerDeposit
            icon = .incoming
        case .none:
            title = L.wallet.controllerTransfer
            subtitle = shortAddress
            icon = .transfer
        }
    case .callContract:
        title = L.wallet.controllerCallContract
        icon = .contract
    case .deployContract:
        title = L.wallet.controllerDeployContract
        icon = .contract
    case .excess:
        title = L.wallet.controllerExcess
        icon = .incoming
    case .unknown:
        title = L.wallet.controllerUnknownOperation
        icon = .contract
    }
    if !item.succeeded {
        subtitle = subtitle.map { L.wallet.controllerFailedSuffix($0) } ?? L.wallet.controllerFailed
    }
    return (title, subtitle, icon)
}

@available(macOS 10.15, *)
func walletShowCardSaveError(_ error: WalletCardUpdateError, context: any AccountContextProtocol, environment: WalletUIEnvironment) {
    let title = L.wallet.controllerStickerSaveErrorTitle
    let text: String?
    switch error {
    case .limitExceeded, .floodWait:
        text = nil
    case .backgroundNotAllowed:
        text = L.wallet.controllerStickerBackgroundNotAllowedError
    case .savedInProfile:
        text = L.wallet.controllerStickerProfileError
    case .invalidSticker, .notOwned, .duplicate, .invalidAddress, .invalidNft:
        text = L.wallet.controllerStickerInvalidError
    case .unavailable, .generic:
        text = L.unscoped.unknownError
    }
    if let text {
        environment.showModalText(for: context.window, text: text, title: title)
    } else {
        environment.showModalText(for: context.window, text: title)
    }
}
