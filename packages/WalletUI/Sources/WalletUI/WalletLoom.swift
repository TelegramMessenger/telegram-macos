import Cocoa
import TGUIKit
import InputDataUI
import LoomUI

public func walletLoomEnvironment(_ base: LoomUIEnvironment) -> LoomUIEnvironment {
    return base.derived {
        var context = base.refresh()
        context.theme.colors["accent"] = walletClassicAccent.cgColor
        return context
    }
}

public class WalletLoomModalController: LoomModalController {
    public override init(_ screen: LoomScreenController, modalInteractions: ModalInteractions? = nil, size: NSSize = NSMakeSize(340, 300)) {
        super.init(screen, modalInteractions: modalInteractions, size: size)
    }

    private func color(_ token: String) -> NSColor {
        return screen.environment.context.theme.colors[token].flatMap { NSColor(cgColor: $0) } ?? .clear
    }

    public override var modalTheme: ModalViewController.Theme {
        return .init(text: color("text"), grayText: color("secondary"), background: .clear, border: .clear, accent: color("accent"), grayForeground: color("surface"), activeBackground: color("card"), activeBorder: color("separator"))
    }
}

final class WalletTransferLoomModalController: WalletLoomModalController {
    override var usesActivePageChrome: Bool { true }
    override var headerContentInset: CGFloat { 56 }
}
