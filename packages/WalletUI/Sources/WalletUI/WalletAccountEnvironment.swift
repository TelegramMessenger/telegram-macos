import Foundation
import InputDataUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils
import LoomCore; import LoomUI; import PlatformServices; import TelegramTheme

public final class WalletAccountEnvironment: WalletUIEnvironment {
    private let context: any AccountContextProtocol
    private let hooks: WalletEnvironmentHooks

    public init(context: any AccountContextProtocol, hooks: WalletEnvironmentHooks) {
        self.context = context
        self.hooks = hooks
    }

    public var account: (any AccountContextProtocol)? { context }

    public var restrictsCollectibleTrading: Bool {
        hooks.restrictsCollectibleTrading()
    }

    public func peerTitle(_ peer: Peer, compact: Bool) -> String {
        compact ? peer.compactDisplayTitle : peer.displayTitle
    }

    public func openChat(_ peerId: PeerId) {
        hooks.openChat(peerId)
    }

    public func openGiftStore(_ gift: StarGift.Gift) {
        LoomScreens.present(LoomScreens.modal("stars.marketplace", context: context, native: ["gift": gift]), for: context.window)
    }

    public func openGift(_ gift: StarGift.UniqueGift) {
        hooks.openGift(gift)
    }

    public func openGiftListing(_ gift: StarGift.UniqueGift) {
        hooks.openGiftListing(gift)
    }

    public func openExternalURL(_ url: String) {
        LinkHooks.shared.openExternalLink(url, false)
    }

    public func prepareOnrampNavigation(_ url: String) -> (() -> Void)? {
        hooks.prepareOnrampNavigation(url)
    }

    public func openAccountProtection() {
        LoomModals.closeAll(in: context.window)
        LoomScreens.open("settings.twostep", context: context, presentation: .push)
    }

    public func openPasscodeSettings() {
        LoomModals.closeAll(in: context.window)
        LoomScreens.open("settings.passcode_settings", context: context, state: ["installsForWallet": .bool(true)], presentation: .push)
    }

    public func openGiftValue(_ gift: StarGift.UniqueGift, shown: @escaping () -> Void) -> Disposable {
        let gifts = context.engine.payments.cachedStarGifts() |> take(1)
        let value = context.engine.payments.getUniqueStarGiftValueInfo(slug: gift.slug)
        return (combineLatest(queue: .mainQueue(), gifts, value) |> take(1)).start(next: { [context, self] gifts, value in
            if let generic = gifts?.first(where: { $0.generic?.id == gift.giftId })?.generic, let value,
               let controller = LoomScreens.modal("stars.nft_value", context: context, native: [
                   "gift": generic,
                   "uniqueGift": gift,
                   "valueInfo": value,
               ]) {
                LoomScreens.present(controller, for: context.window)
            } else {
                showWalletNotice("unknownError", environment: self, for: context.window)
            }
            shown()
        })
    }

    public func presentDismissableAlert(window: PlatformWindow, header: String?, text: String?, ok: String) -> () -> Void {
        showDismissableModalAlert(for: window, data: ModalAlertData(title: header, info: text ?? "", ok: ok), presentation: walletAlertPresentation)
    }

    public func webFilePhoto(photo: TelegramMediaWebFile, scale: CGFloat, useActualDimensions: Bool) -> Signal<ImageDataTransformation, NoError> {
        hooks.webFilePhoto(context.account, photo, scale, useActualDimensions)
    }

    public func ownerAvatar(_ peer: Peer, size: NSSize, font: LoomFont) -> Signal<LoomPixelImage?, NoError> {
        peerAvatarImage(account: context.account, photo: .peer(peer, peer.smallProfileImage, peer.namePeerColor, peerDisplayLetters(peer), nil, nil), displayDimensions: size, font: font, genCap: true, synchronousLoad: false) |> map { $0.0 }
    }
}
