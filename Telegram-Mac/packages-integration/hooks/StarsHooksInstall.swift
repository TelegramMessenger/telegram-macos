import AppWiring
import TelegramCore
import StarsUI
import WalletContext
import TelegramContext

func installStarsUIHooks() {
    StarsHooks.onchainGiftTransferAddress = { address in
        guard #available(macOS 10.15, *) else { return nil }
        return WalletContext.transferAddress(from: address)
    }
    #if APP_STORE
    StarGift.UniqueGift.resaleOnlyForStars = true
    #endif
}

@available(macOS 10.15, *)
func giftWalletAddress(_ context: any AccountContextProtocol) -> String? {
    guard let wallet = (context as? AccountContext)?.walletContext, case let .wallet(info) = wallet.stateValue.phase else { return nil }
    return info.address
}
