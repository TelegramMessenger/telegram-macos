import Cocoa
import ColorPalette
import InputDataUI
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import TelegramCore
import TelegramTheme
import TGUIKit

func walletAddressInfoIcon() -> CGImage? {
    guard let url = Bundle.module.url(forResource: "WalletAddressInfo", withExtension: "pdf"), let image = NSImage(contentsOf: url) else {
        return nil
    }
    return image.precomposed(walletClassicAccent)
}

func walletRecipientInfoEnvironment() -> LoomUIEnvironment? {
    guard let base = InputDataUIHooks.shared.loomEnvironment(walletAlertPresentation) else { return nil }
    return base.derived {
        var context = base.refresh()
        let palette = walletAlertPalette(theme.colors)
        context.theme.colors["walletInfoGray"] = palette.darkGrayText.cgColor
        context.theme.colors["walletAddressDim"] = palette.text.withMultipliedAlpha(0.32).cgColor
        return context
    }
}

func walletRecipientInfoContent(environment: WalletUIEnvironment, peer: EnginePeer?, address: String, linksPeer: Bool) -> (title: String, state: [String: Value]) {
    let linkText: String?
    let title: String
    if let peer {
        if let username = peer.addressName, !username.isEmpty {
            linkText = "@\(username)"
        } else {
            linkText = environment.peerTitle(peer._asPeer(), compact: false)
        }
        title = L.wallet.linkedRecipientRowItemPeerWallet(environment.peerTitle(peer._asPeer(), compact: true))
    } else {
        linkText = nil
        title = L.wallet.linkedRecipientRowItemUnlinkedWallet
    }
    return (title, [
        "linkText": linkText.map(Value.string) ?? .null,
        "linksPeer": .bool(linksPeer),
        "address": .string(address),
        "addressSpans": .list(walletAddressGridSpans(address, dimToken: "walletAddressDim")),
        "glassAppearance": .string(theme.colors.isDark ? "dark" : "light"),
    ])
}

func walletRecipientInfoMeta() -> [String: Value] {
    let monochrome = theme.colors.parent.isMonochrome
    return [
        "modalBackground": .string(monochrome ? (theme.colors.isDark ? "surface" : "card") : "background"),
        "border": .bool(monochrome),
    ]
}

func walletRecipientInfoLoomLibrary(environment: WalletUIEnvironment, window: Window, address: String) -> LoomLibraries {
    let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
    libraries.implementAction("walletTransaction.copyAddress") { [weak window] args, _ in
        guard let window else { return }
        walletCopyAddress(args.first?.text ?? address, environment: environment, window: window)
    }
    return libraries
}
