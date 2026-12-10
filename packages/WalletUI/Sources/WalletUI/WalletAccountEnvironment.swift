import ModalAlerts
import Cocoa
import InputDataUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import LottiePlayer
import TelegramUtils
import TGUIKit

public final class WalletAccountEnvironment: WalletUIEnvironment {
    private let context: any AccountContextProtocol
    private let hooks: WalletEnvironmentHooks

    public init(context: any AccountContextProtocol, hooks: WalletEnvironmentHooks) {
        self.context = context
        self.hooks = hooks
    }

    public var restrictsCollectibleTrading: Bool {
        hooks.restrictsCollectibleTrading()
    }

    public func peerTitle(_ peer: Peer, compact: Bool) -> String {
        compact ? TelegramUtilsHooks.shared.peerCompactTitle(peer) : TelegramUtilsHooks.shared.peerTitle(peer)
    }

    public func openChat(_ peerId: PeerId) {
        hooks.openChat(peerId)
    }

    public func rarityBadgeColor(_ rarity: StarGift.UniqueGift.Attribute.Rarity) -> NSColor? {
        hooks.rarityBadgeColor(rarity)
    }

    public func openGiftStore(_ gift: StarGift.Gift) {
        hooks.openGiftStore(gift)
    }

    public func openGift(_ gift: StarGift.UniqueGift) {
        hooks.openGift(gift)
    }

    public func openGiftListing(_ gift: StarGift.UniqueGift) {
        hooks.openGiftListing(gift)
    }

    public func openExternalURL(_ url: String) {
        hooks.openExternalURL(url)
    }

    public func prepareOnrampNavigation(_ url: String) -> (() -> Void)? {
        hooks.prepareOnrampNavigation(url)
    }

    public func shortTimestamp(hours: Int32, minutes: Int32) -> String {
        stringForShortTimestamp(hours: hours, minutes: minutes)
    }

    public func openAccountProtection() {
        closeAllModals(window: context.window)
        LoomScreens.open("settings.twostep", context: context, presentation: .push)
    }

    public func openPasscodeSettings() {
        closeAllModals(window: context.window)
        LoomScreens.open("settings.passcode_settings", context: context, native: ["installsForWallet": true], presentation: .push)
    }

    public func openGiftValue(_ gift: StarGift.UniqueGift) {
        let gifts = context.engine.payments.cachedStarGifts() |> take(1)
        let value = context.engine.payments.getUniqueStarGiftValueInfo(slug: gift.slug)
        _ = showModalProgress(signal: combineLatest(queue: .mainQueue(), gifts, value), for: context.window).start(next: { [context] gifts, value in
            if let generic = gifts?.first(where: { $0.generic?.id == gift.giftId })?.generic, let value,
               let controller = LoomScreens.modal("stars.nft_value", context: context, native: [
                   "gift": generic,
                   "uniqueGift": gift,
                   "valueInfo": value,
               ]) {
                showModal(with: controller, for: context.window)
            }
        })
    }

    public func presentAlert(window: Window, header: String?, text: String?, ok: String, onClose: (() -> Void)?) {
        ModalAlerts.alert(for: window, header: header, info: text, ok: ok, onDeinit: onClose, presentation: walletAlertPresentation)
    }

    public func presentDismissableAlert(window: Window, header: String?, text: String?, ok: String) -> () -> Void {
        showDismissableModalAlert(for: window, data: ModalAlertData(title: header, info: text ?? "", ok: ok), presentation: walletAlertPresentation)
    }

    public func presentConfirmation(window: Window, header: String, text: String?, ok: String, cancel: String, buttonStyle: Bool, confirmed: @escaping () -> Void, cancelled: @escaping () -> Void) {
        if buttonStyle {
            ModalAlerts.verifyAlert_button(for: window, header: header, information: text, ok: ok, cancel: cancel, successHandler: { _ in confirmed() }, cancelHandler: cancelled, presentation: walletAlertPresentation)
        } else {
            ModalAlerts.verifyAlert(for: window, header: header, information: text, ok: ok, cancel: cancel, successHandler: { _ in confirmed() }, cancelHandler: cancelled, presentation: walletAlertPresentation)
        }
    }

    public func presentConfirmation(window: Window, header: String, text: String?, ok: String, cancel: String, option: String, optionIsSelected: Bool, confirmed: @escaping (Bool) -> Void, cancelled: @escaping () -> Void) {
        ModalAlerts.verifyAlert(for: window, header: header, information: text, ok: ok, cancel: cancel, option: option, optionIsSelected: optionIsSelected, successHandler: { result in
            confirmed(result == .thrid)
        }, cancelHandler: cancelled, presentation: walletAlertPresentation)
    }

    public func presentText(window: Window, text: String, title: String?, button: String?, callback: ((String) -> Void)?) {
        TGUIKit.showModalText(for: window, text: text, title: title, button: button, callback: callback)
    }

    public func copyToClipboard(_ text: String) {
        TGUIKit.copyToClipboard(text)
    }

    public func menuImage(_ image: WalletUIMenuImage) -> ((NSColor, ContextMenuItem) -> AppMenuItemImageDrawable)? {
        switch image {
        case .menu_folder_coin: return LoomAppMenuHooks.menuAnimationIcon("menu_folder_coin")
        case .menu_folder_lock: return LoomAppMenuHooks.menuAnimationIcon("menu_folder_lock")
        case .menu_apps: return LoomAppMenuHooks.menuAnimationIcon("menu_apps")
        case .menu_show_info: return LoomAppMenuHooks.menuAnimationIcon("menu_show_info")
        case .menu_open_with: return LoomAppMenuHooks.menuAnimationIcon("menu_open_with")
        case .menu_plus: return LoomAppMenuHooks.menuAnimationIcon("menu_plus")
        case .menu_message: return LoomAppMenuHooks.menuAnimationIcon("menu_message")
        case .menu_lock: return LoomAppMenuHooks.menuAnimationIcon("menu_lock")
        case .menu_cloud: return LoomAppMenuHooks.menuAnimationIcon("menu_cloud")
        case .menu_gram: return LoomAppMenuHooks.menuAnimationIcon("menu_gram")
        case .menu_globe: return LoomAppMenuHooks.menuAnimationIcon("menu_globe")
        case .menu_change_colors: return LoomAppMenuHooks.menuAnimationIcon("menu_change_colors")
        case .menu_add: return LoomAppMenuHooks.menuAnimationIcon("menu_add")
        case .menu_hide: return LoomAppMenuHooks.menuAnimationIcon("menu_hide")
        }
    }

    public func webFilePhoto(photo: TelegramMediaWebFile, scale: CGFloat, useActualDimensions: Bool) -> Signal<ImageDataTransformation, NoError> {
        hooks.webFilePhoto(context.account, photo, scale, useActualDimensions)
    }

    public func ownerAvatar(_ peer: Peer, size: NSSize, font: NSFont) -> Signal<CGImage?, NoError> {
        peerAvatarImage(account: context.account, photo: .peer(peer, peer.smallProfileImage, peer.namePeerColor, TelegramUtilsHooks.shared.peerLetters(peer), nil, nil), displayDimensions: size, font: font, genCap: true, synchronousLoad: false) |> map { $0.0 }
    }

    public func setCollectibleAnimation(in view: Control, contents: Data?, key: String, size: NSSize) {
        let player: LottiePlayerView
        if let existing = view.subviews.first as? LottiePlayerView {
            player = existing
        } else {
            view.autoresizesSubviews = true
            player = LottiePlayerView(frame: view.bounds)
            player.autoresizingMask = [.width, .height]
            player.isEventLess = true
            view.addSubview(player)
            view.set(handler: { [weak player] _ in
                guard let player, let animation = player.animation else {
                    return
                }
                player.set(animation, reset: true, saveContext: false, animated: false)
            }, for: .Click)
        }
        guard let contents else {
            player.set(nil, animated: false)
            return
        }
        let animation = LottieAnimation(compressed: contents, key: LottieAnimationEntryKey(key: .bundle(key), size: size), type: .lottie, cachePurpose: .none, playPolicy: .onceEnd, maximumFps: 60, colors: [], metalSupport: false)
        player.set(animation, reset: true, saveContext: false, animated: false)
    }

    public func makeCollectibleRibbon() -> (any WalletCollectibleRibbonHost)? {
        hooks.makeCollectibleRibbon()
    }
}
