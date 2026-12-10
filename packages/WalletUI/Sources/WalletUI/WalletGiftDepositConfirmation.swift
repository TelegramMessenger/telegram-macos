import Cocoa
import ColorPalette
import CurrencyFormat
import PeerAvatarHooks
import InputDataUI
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TGUIKit

public func walletMoveActionIcon(_ name: String, diameter: CGFloat = 40) -> CGImage? {
    guard let glyph = NSImage(named: name)?.precomposed(.white) else { return nil }
    return generateImage(NSMakeSize(diameter, diameter), rotatedContext: { size, context in
        context.clear(size.bounds)
        context.addEllipse(in: size.bounds)
        context.clip()
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [NSColor(0x72d5fd).cgColor, NSColor(0x2a9ef1).cgColor] as CFArray, locations: [0, 1]) {
            context.drawLinearGradient(gradient, start: .zero, end: NSMakePoint(0, size.height), options: [])
        }
        context.draw(glyph, in: size.bounds.insetBy(dx: diameter / 8, dy: diameter / 8))
    })
}

@available(macOS 10.15, *)
func walletGiftDepositConfirmationController(context: any AccountContextProtocol, environment: WalletUIEnvironment, networkFee: Signal<Int64?, NoError>, confirmed: @escaping () -> Void) -> ModalViewController? {
    guard let base = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let peer = context.myPeer
    let avatars = FeaturePeerAvatars.make(account: context.account, fallback: nil, placeholderFont: { _ in .avatar(16) })
    var avatar = ""
    if let peer {
        avatars.update([peer])
        avatar = FeaturePeerAvatars.name(peer.id)
    }
    let phone = (peer as? TelegramUser)?.phone.flatMap { $0.isEmpty ? nil : "+" + $0 } ?? ""
    let profileName = peer.map { environment.peerTitle($0, compact: false) } ?? L.accountSettings.myProfile
    let monochrome = theme.colors.parent.isMonochrome
    guard let modal = LoomScreens.make(.bundled(id: "wallet.giftDepositConfirmation", bundle: .module), environment: walletGiftDepositLoomEnvironment(base), account: context,
                                 state: ["profileName": .string(profileName), "phone": .string(phone), "avatar": .string(avatar)],
                                 libraries: walletGiftDepositLoomLibrary(networkFee: networkFee),
                                 images: avatars,
                                 modal: { WalletLoomModalController($0, modalInteractions: $1, size: $2) },
                                 buttonTheme: { ModalViewController.Theme(text: theme.colors.darkGrayText, accent: walletClassicAccent) },
                                 meta: [
                                    "width": .double(Double(walletGiftDepositWidth(ok: L.gift.moveToWalletMove, cancel: L.modal.cancel))),
                                    "modalBackground": .string(monochrome ? (theme.colors.isDark ? "surface" : "card") : "background"),
                                    "border": .bool(monochrome)
                                 ],
                                 onResult: { _ in confirmed() }) as? LoomModalController else { return nil }
    return modal
}
