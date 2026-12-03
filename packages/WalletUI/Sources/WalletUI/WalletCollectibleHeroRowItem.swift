import Cocoa
import Localization
import TelegramCore
import WalletContext

let walletCollectibleGiftTraitKeys = ["model", "backdrop", "symbol"]

struct WalletCollectibleGiftTrait: Equatable {
    let name: String
    let rarity: StarGift.UniqueGift.Attribute.Rarity?
}

enum WalletCollectibleTransferRoute: Equatable {
    case transfer
    case restoreSigningAccess
    case enterRecoveryPhrase
    case unavailable
}

@available(macOS 10.15, *)
func walletCollectibleTransferRoute(_ phase: WalletContext.Phase) -> WalletCollectibleTransferRoute {
    guard case let .wallet(info) = phase else {
        return .unavailable
    }
    if info.canSign {
        return .transfer
    } else if info.canExportPhrase {
        return .restoreSigningAccess
    } else {
        return .enterRecoveryPhrase
    }
}

@available(macOS 10.15, *)
func walletCollectibleKindText(_ kind: WalletContext.Collectible.Kind) -> String {
    switch kind {
    case .gift:
        return L.wallet.collectibleDetailsControllerCollectibleGift
    case .username:
        return L.wallet.collectibleDetailsControllerUsername
    case .anonymousNumber:
        return L.wallet.collectibleDetailsControllerAnonymousNumber
    case .other:
        return L.wallet.collectibleDetailsControllerCollectible
    }
}

@available(macOS 10.15, *)
func walletCollectiblesPageToRequest(index: Int, count: Int, state: WalletContext.CollectiblesState, requestedPage: WalletContext.CollectiblesState.PageId?, failedPage: WalletContext.CollectiblesState.PageId?, hasActiveOperation: Bool) -> WalletContext.CollectiblesState.PageId? {
    guard count > 0,
          index >= max(0, count - 2),
          let page = state.nextPage,
          !state.isRefreshing,
          !state.isLoadingMore,
          state.error == nil || failedPage == nil,
          !hasActiveOperation else {
        return nil
    }
    guard requestedPage != page else {
        return nil
    }
    return page
}

enum WalletCollectibleActionRowItem {
    enum Action: String, CaseIterable {
        case transfer
        case wear
        case sell
        case manageListing
        case viewOnFragment
        case applyColor
        case restrictedColor
        case removeColor
        case addToCard
        case removeFromCard

        var title: String {
            switch self {
            case .transfer: return L.wallet.collectibleDetailsControllerActionTransfer
            case .wear: return L.wallet.collectibleDetailsControllerActionWear
            case .sell: return L.wallet.collectibleDetailsControllerActionSell
            case .manageListing: return L.wallet.collectibleDetailsControllerManageListing
            case .viewOnFragment: return L.wallet.collectibleDetailsControllerViewOnFragment
            case .applyColor, .restrictedColor: return L.wallet.collectibleHeaderApplyColor
            case .removeColor: return L.wallet.collectibleHeaderRemoveColor
            case .addToCard: return L.wallet.collectibleHeaderAddToCard
            case .removeFromCard: return L.wallet.collectibleHeaderRemoveFromCard
            }
        }

        var menuTitle: String {
            switch self {
            case .applyColor, .restrictedColor: return L.wallet.collectablesApplyColor
            case .removeColor: return L.wallet.collectablesRemoveColor
            case .addToCard: return L.wallet.collectablesAddToCard
            case .removeFromCard: return L.wallet.collectablesRemoveFromCard
            case .transfer, .wear, .sell, .manageListing, .viewOnFragment: return title
            }
        }

        var image: NSImage? {
            switch self {
            case .transfer: return NSImage(named: "Icon_NFT_Transfer")
            case .wear: return NSImage(named: "Icon_NFT_Wear")
            case .sell, .manageListing, .viewOnFragment: return NSImage(named: "Icon_Nft_Sell")
            case .applyColor, .restrictedColor: return NSImage(named: "Wallet_Collectible_ApplyColor")
            case .removeColor: return NSImage(named: "Wallet_Collectible_RemoveColor")
            case .addToCard: return NSImage(named: "Wallet_Collectible_AddToCard")
            case .removeFromCard: return NSImage(named: "Wallet_Collectible_RemoveFromCard")
            }
        }
    }
}

func walletCollectibleExplorerUrl(explorerUrl: String, address: String) -> String? {
    guard let encodedAddress = address.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed), !encodedAddress.isEmpty else {
        return nil
    }
    let baseUrl = explorerUrl.hasSuffix("/") ? explorerUrl : explorerUrl + "/"
    return baseUrl + encodedAddress
}

@available(macOS 10.15, *)
func walletCollectibleFragmentUrl(_ collectible: WalletContext.Collectible) -> String? {
    let path: String
    var value: String
    switch collectible.kind {
    case .username:
        path = "username"
        value = collectible.name.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "@"))
        if value.lowercased().hasSuffix(".t.me") {
            value.removeLast(".t.me".count)
        }
    case .anonymousNumber:
        path = "number"
        value = collectible.name.filter(\.isNumber)
    case .gift:
        path = "gift"
        value = collectible.giftSlug ?? ""
    case .other:
        return nil
    }
    guard !value.isEmpty else {
        return nil
    }
    var allowed = CharacterSet.urlPathAllowed
    allowed.remove(charactersIn: "/?#%")
    guard let encoded = value.addingPercentEncoding(withAllowedCharacters: allowed) else {
        return nil
    }
    return "https://fragment.com/\(path)/\(encoded)"
}
