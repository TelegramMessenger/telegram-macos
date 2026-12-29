import ChatModeTypes
import Foundation
import InputDataUI
import LoomCore
import LoomUI
import PlatformServices
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils

@available(macOS 10.15, *)
var walletRestrictsTrading: Bool { WalletUIHooks.shared == nil || StarGift.UniqueGift.resaleOnlyForStars }

@available(macOS 10.15, *)
func walletOnrampNavigation(_ context: any AccountContextProtocol, _ url: String) -> (() -> Void)? {
    WalletUIHooks.shared?.onrampNavigation(context, url)
}

func openWalletSettingsPage(_ id: String, context: any AccountContextProtocol, state: [String: Value] = [:]) {
    LoomModals.closeAll(in: context.window)
    LoomScreens.open(id, context: context, state: state, presentation: .push)
}

func openWalletGift(_ source: StarGiftNftSource, _ gift: StarGift.UniqueGift, context: any AccountContextProtocol) {
    LoomScreens.present("stars.gift.nft", context: context, native: ["gift": StarGift.unique(gift), "source": source])
}

@available(macOS 10.15, *)
func openWalletGiftValue(_ gift: StarGift.UniqueGift, context: any AccountContextProtocol, shown: @escaping () -> Void) -> Disposable {
    let gifts = context.engine.payments.cachedStarGifts() |> take(1)
    let value = context.engine.payments.getUniqueStarGiftValueInfo(slug: gift.slug)
    return (combineLatest(queue: .mainQueue(), gifts, value) |> take(1)).start(next: { gifts, value in
        if let generic = gifts?.first(where: { $0.generic?.id == gift.giftId })?.generic, let value,
           let controller = LoomScreens.modal("stars.nft_value", context: context, native: ["gift": generic, "uniqueGift": gift, "valueInfo": value]) {
            LoomScreens.present(controller, for: context.window)
        } else {
            showWalletNotice("unknownError", context: context, for: context.window)
        }
        shown()
    })
}

func walletOwnerAvatar(_ context: any AccountContextProtocol, _ peer: TelegramUser) -> Signal<LoomPixelImage?, NoError> {
    peerAvatarImage(account: context.account, photo: .peer(peer, peer.smallProfileImage, EnginePeer(peer).namePeerColor, peerDisplayLetters(peer), nil, nil),
                    displayDimensions: CGSize(width: 88, height: 88), font: .medium(40), genCap: true, synchronousLoad: false) |> map { $0.0 }
}
