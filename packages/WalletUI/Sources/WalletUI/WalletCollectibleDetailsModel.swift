import LoomCore
import TelegramCore
import WalletContext

func walletGiftRarityValue(_ rarity: StarGift.UniqueGift.Attribute.Rarity) -> Value {
    switch rarity {
    case let .permille(value): return .int(Int(value))
    case .rare: return "rare"
    case .epic: return "epic"
    case .legendary: return "legendary"
    case .uncommon: return "uncommon"
    }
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
