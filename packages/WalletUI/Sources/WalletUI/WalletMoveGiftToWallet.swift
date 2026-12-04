import Cocoa
import ColorPalette
import InputDataUI
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import TelegramTheme
import TGUIKit


@available(macOS 10.15, *)
public func walletMoveGiftToWalletController(address: String, copyAddress: @escaping () -> Void, confirmed: @escaping () -> Void, closed: @escaping () -> Void) -> ModalViewController? {
    guard let environment = walletMoveGiftEnvironment() else { return nil }
    let width = walletGiftDepositWidth(ok: L.gift.moveToWalletMove, cancel: L.modal.cancel)
    let path = walletMoveGiftPath(width: width)
    let monochrome = theme.colors.parent.isMonochrome
    guard let modal = LoomScreens.make(.bundled(id: "wallet.moveGiftToWallet", bundle: .module), environment: environment, account: nil,
                                       buttonTitle: L.gift.moveToWalletMove,
                                       state: [
                                           "intro": .string(L.gift.moveToWalletText),
                                           "appear": .string(L.gift.moveToWalletLocation),
                                           "address": .string(address),
                                           "addressSpans": .list(walletAddressGridSpans(address, dimToken: "walletAddressDim")),
                                           "copyLabel": .string(L.voiceOver.commonCopy),
                                           "path": .list(path.items),
                                           "pathSpoken": .string(path.spoken),
                                           "pathHeight": .double(Double(path.height)),
                                       ],
                                       libraries: walletMoveGiftToWalletLoomLibrary(copyAddress: copyAddress),
                                       modal: { WalletLoomModalController($0, modalInteractions: $1, size: $2) },
                                       buttonTheme: { ModalViewController.Theme(text: theme.colors.darkGrayText, accent: walletClassicAccent) },
                                       meta: [
                                           "width": .double(Double(width)),
                                           "modalBackground": .string(monochrome ? (theme.colors.isDark ? "surface" : "card") : "background"),
                                           "border": .bool(monochrome),
                                       ],
                                       onResult: { result in
                                           if result.isTruthy {
                                               confirmed()
                                           }
                                       },
                                       onClose: closed) as? LoomModalController else { return nil }
    return modal
}
