import Cocoa
import ColorPalette
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import TelegramTheme
import TGUIKit

let walletMoveGiftPathSpacing: [CGFloat] = [3, 4, 4, 3, 4, 4, 3, 0]
let walletMoveGiftPathIconSize: CGFloat = 14

func walletMoveGiftEnvironment() -> LoomUIEnvironment? {
    guard let base = InputDataUIHooks.shared.loomEnvironment(walletAlertPresentation) else { return nil }
    return base.derived {
        var context = base.refresh()
        let palette = walletAlertPalette(theme.colors)
        let pathColor = palette.text.withAlphaComponent(0.5)
        context.theme.colors["moveGiftGray"] = palette.darkGrayText.cgColor
        context.theme.colors["moveGiftPath"] = pathColor.cgColor
        context.theme.colors["walletAddressDim"] = palette.text.withMultipliedAlpha(0.32).cgColor
        let fallback = context.theme.images
        let images: [String: CGImage] = [
            "walletMoveGift:settings": NSImage(named: "Wallet_PathSettings")?.precomposed(pathColor),
            "walletMoveGift:gram": NSImage(named: "Wallet_PathGram")?.precomposed(),
            "walletMoveGift:gift": NSImage(named: "Wallet_PathGift")?.precomposed(pathColor),
        ].compactMapValues { $0 }
        context.theme.images = { images[$0] ?? fallback?($0) }
        return context
    }
}

@available(macOS 10.15, *)
private func walletMoveGiftPath(titles: [String], width: CGFloat) -> Value {
    let measured = titles.map { WalletDetailsLoomLibrary.measure(.initialize(string: $0, color: .black, font: .normal(12)), width: .greatestFiniteMagnitude).size }
    let chevron = WalletDetailsLoomLibrary.measure(.initialize(string: "›", color: .black, font: .normal(14)), width: .greatestFiniteMagnitude).size
    let available = max(0, width - 24 - walletMoveGiftPathIconSize * 3 - chevron.width * 2 - walletMoveGiftPathSpacing.reduce(0, +))
    let total = measured.reduce(CGFloat(0)) { $0 + $1.width }
    let scale = total > available && total > 0 ? available / total : 1
    let widths = measured.map { ceil($0.width * scale) }
    let height = max(walletMoveGiftPathIconSize, chevron.height, measured.map(\.height).max() ?? 0)
    let icons = ["walletMoveGift:settings", "walletMoveGift:gram", "walletMoveGift:gift"]
    func icon(_ index: Int, _ after: Int) -> Value {
        .record(["kind": .string("icon"), "image": .string(icons[index]), "after": .double(Double(walletMoveGiftPathSpacing[after]))])
    }
    func text(_ index: Int, _ after: Int) -> Value {
        .record(["kind": .string("text"), "titleIndex": .int(index), "size": .double(12), "width": .double(Double(widths[index])), "after": .double(Double(walletMoveGiftPathSpacing[after]))])
    }
    func chevronItem(_ after: Int) -> Value {
        .record(["kind": .string("text"), "size": .double(14), "width": .double(Double(ceil(chevron.width))), "after": .double(Double(walletMoveGiftPathSpacing[after]))])
    }
    let items = [icon(0, 0), text(0, 1), chevronItem(2), icon(1, 3), text(1, 4), chevronItem(5), icon(2, 6), text(2, 7)]
    return .record(["items": .list(items), "height": .double(Double(height))])
}

@available(macOS 10.15, *)
func walletMoveGiftToWalletLoomLibrary(copyAddress: @escaping () -> Void) -> LoomLibraries {
    let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
    libraries.implement("walletMoveGift.path") { args in
        guard args.count == 2, let labels = args[0].asList, labels.count == 3, let width = args[1].asDouble else { return .null }
        return walletMoveGiftPath(titles: labels.map(\.text), width: CGFloat(width))
    }
    libraries.implementAction("walletTransaction.copyAddress") { _, _ in
        copyAddress()
    }
    return libraries
}
