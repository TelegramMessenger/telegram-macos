import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import Localization

public enum WalletUIMenuImage {
    case menu_folder_coin
    case menu_folder_lock
    case menu_apps
    case menu_show_info
    case menu_open_with
    case menu_plus
    case menu_message
    case menu_lock
    case menu_cloud
    case menu_gram
    case menu_globe
    case menu_change_colors
    case menu_add
    case menu_hide
}

public protocol WalletCollectibleRibbonHost: AnyObject {
    var view: NSView { get }
    func update(text: String, outerColor: NSColor?, isDark: Bool)
    func cardFrame(in bounds: NSSize) -> NSRect
}

public protocol WalletUIEnvironment: AnyObject {
    var restrictsCollectibleTrading: Bool { get }
    func shortTimestamp(hours: Int32, minutes: Int32) -> String
    func peerTitle(_ peer: Peer, compact: Bool) -> String
    func openChat(_ peerId: PeerId)
    func openAccountProtection()
    func openPasscodeSettings()
    func rarityBadgeColor(_ rarity: StarGift.UniqueGift.Attribute.Rarity) -> NSColor?
    func openGiftValue(_ gift: StarGift.UniqueGift)
    func openGiftStore(_ gift: StarGift.Gift)
    func openGift(_ gift: StarGift.UniqueGift)
    func openGiftListing(_ gift: StarGift.UniqueGift)
    func openExternalURL(_ url: String)
    func prepareOnrampNavigation(_ url: String) -> (() -> Void)?
    func presentAlert(window: Window, header: String?, text: String?, ok: String, onClose: (() -> Void)?)
    func presentDismissableAlert(window: Window, header: String?, text: String?, ok: String) -> () -> Void
    func presentConfirmation(window: Window, header: String, text: String?, ok: String, cancel: String, buttonStyle: Bool, confirmed: @escaping () -> Void, cancelled: @escaping () -> Void)
    func presentConfirmation(window: Window, header: String, text: String?, ok: String, cancel: String, option: String, optionIsSelected: Bool, confirmed: @escaping (Bool) -> Void, cancelled: @escaping () -> Void)
    func presentText(window: Window, text: String, title: String?, button: String?, callback: ((String) -> Void)?)
    func copyToClipboard(_ text: String)
    func menuImage(_ image: WalletUIMenuImage) -> ((NSColor, ContextMenuItem) -> AppMenuItemImageDrawable)?
    func webFilePhoto(photo: TelegramMediaWebFile, scale: CGFloat, useActualDimensions: Bool) -> Signal<ImageDataTransformation, NoError>
    func ownerAvatar(_ peer: Peer, size: NSSize, font: NSFont) -> Signal<CGImage?, NoError>
    func setCollectibleAnimation(in view: Control, contents: Data?, key: String, size: NSSize)
    func makeCollectibleRibbon() -> (any WalletCollectibleRibbonHost)?
}

extension WalletUIEnvironment {
    public var restrictsCollectibleTrading: Bool { false }
    public func makeCollectibleRibbon() -> (any WalletCollectibleRibbonHost)? { nil }

    func alert(for window: Window, header: String? = "Telegram", info: String?, ok: String = L.modal.ok, onClose: (() -> Void)? = nil) {
        presentAlert(window: window, header: header, text: info, ok: ok, onClose: onClose)
    }

    func dismissableAlert(for window: Window, header: String? = "Telegram", info: String?, ok: String = L.modal.ok) -> () -> Void {
        presentDismissableAlert(window: window, header: header, text: info, ok: ok)
    }

    func verifyAlert(for window: Window, header: String, information: String?, ok: String, cancel: String, successHandler: @escaping (Bool) -> Void, cancelHandler: @escaping () -> Void = {}) {
        presentConfirmation(window: window, header: header, text: information, ok: ok, cancel: cancel, buttonStyle: false, confirmed: { successHandler(true) }, cancelled: cancelHandler)
    }

    func verifyAlert(for window: Window, header: String, information: String?, ok: String, cancel: String, option: String, optionIsSelected: Bool, successHandler: @escaping (Bool) -> Void, cancelHandler: @escaping () -> Void = {}) {
        presentConfirmation(window: window, header: header, text: information, ok: ok, cancel: cancel, option: option, optionIsSelected: optionIsSelected, confirmed: successHandler, cancelled: cancelHandler)
    }

    func verifyAlert_button(for window: Window, header: String, information: String?, ok: String, cancel: String, successHandler: @escaping (Bool) -> Void, cancelHandler: @escaping () -> Void = {}) {
        presentConfirmation(window: window, header: header, text: information, ok: ok, cancel: cancel, buttonStyle: true, confirmed: { successHandler(true) }, cancelled: cancelHandler)
    }

    func showModalText(for window: Window, text: String, title: String? = nil, button: String? = nil, callback: ((String) -> Void)? = nil) {
        presentText(window: window, text: text, title: title, button: button, callback: callback)
    }

    func webFilePhoto(photo: TelegramMediaWebFile, scale: CGFloat) -> Signal<ImageDataTransformation, NoError> {
        return webFilePhoto(photo: photo, scale: scale, useActualDimensions: false)
    }
}
