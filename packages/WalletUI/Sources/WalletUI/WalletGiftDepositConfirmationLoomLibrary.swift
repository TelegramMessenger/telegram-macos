import Cocoa
import CurrencyFormat
import InputDataUI
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import SwiftSignalKit
import TelegramTheme
import TGUIKit

func walletGiftDepositLoomEnvironment(_ base: LoomUIEnvironment) -> LoomUIEnvironment {
    let wallet = walletLoomEnvironment(base)
    return base.derived {
        var context = wallet.refresh()
        let palette = theme.colors
        let pathColor = palette.text.withAlphaComponent(0.5)
        context.theme.colors["giftDepositProfile"] = palette.text.withAlphaComponent(0.06).cgColor
        context.theme.colors["giftDepositPath"] = pathColor.cgColor
        let fallback = context.theme.images
        let images: [String: CGImage] = [
            "walletGiftDeposit:Wallet_PathUser": NSImage(named: "Wallet_PathUser")?.precomposed(pathColor),
            "walletGiftDeposit:Wallet_PathGift": NSImage(named: "Wallet_PathGift")?.precomposed(pathColor),
        ].compactMapValues { $0 }
        context.theme.images = { images[$0] ?? fallback?($0) }
        return context
    }
}

func walletGiftDepositWidth(ok: String, cancel: String) -> CGFloat {
    func labelWidth(_ text: String) -> CGFloat {
        NSAttributedString.initialize(string: text, font: .medium(.text)).sizeFittingWidth(.greatestFiniteMagnitude).width
    }
    let okWidth = labelWidth(ok) + 40
    let cancelWidth = max(labelWidth(cancel) + 40, okWidth - 80)
    let alertWidth = cancelWidth + okWidth + 10 + 40
    let halvesWidth = 2 * (max(labelWidth(ok), labelWidth(cancel)) + 40) + 50
    return round(max(alertWidth, halvesWidth, 280))
}

func walletGiftDepositLoomLibrary(networkFee: Signal<Int64?, NoError>) -> LoomLibraries {
    let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
    libraries.implementSource("walletGiftDeposit.fee") { _, _, update in
        let disposable = (networkFee |> take(1) |> deliverOnMainQueue).start(next: { fee in
            guard let fee else { return }
            update(.string(L.wallet.sendControllerNetworkFee + " " + formatGramsText(fee, maxDecimalPositions: 5)))
        })
        return { disposable.dispose() }
    }
    return libraries
}
