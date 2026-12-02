import Cocoa
import TGUIKit
import TelegramTheme
import TelegramContext
import InputDataUI
import WalletContext
import LoomCore
import LoomUI
import LoomTelegram

private let walletInfoAccentIcons = ["Wallet_InfoFast", "Wallet_InfoCheap", "Wallet_InfoVerified", "Wallet_InfoSend", "Wallet_InfoTrade", "Wallet_InfoStore", "Wallet_InfoUseful", "Wallet_InfoHidden", "Wallet_InfoWarning", "Wallet_InfoShield"]
private let walletInfoTextIcons = ["Wallet_InfoAttach", "Wallet_InfoSettings"]

public func walletInfoLoomEnvironment(_ base: LoomUIEnvironment) -> LoomUIEnvironment {
    let wallet = walletLoomEnvironment(base)
    return base.derived {
        var context = wallet.refresh()
        let fallback = context.theme.images
        var icons: [String: CGImage] = [:]
        for name in walletInfoAccentIcons {
            icons["icon.\(name)"] = NSImage(named: name)?.precomposed(walletClassicAccent)
        }
        for name in walletInfoTextIcons {
            icons["icon.\(name)"] = NSImage(named: name)?.precomposed(theme.colors.grayText)
        }
        context.theme.images = { [icons] name in
            icons[name] ?? fallback?(name)
        }
        return context
    }
}

@available(macOS 10.15, *)
func walletInfoLoomLibrary(context: any AccountContextProtocol, environment: WalletUIEnvironment, walletContext: WalletContext) -> LoomLibraries {
    let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
    libraries.implementSource("wallet.infoFacts") { _, _, update in
        let fiat = walletContext.stateValue.fiat
        var rate = ""
        if let selected = fiat.selectedRate, selected.unitsPerGram.isFinite, selected.unitsPerGram > 0.0 {
            rate = formatFiatValue(selected.unitsPerGram, currencySymbol: fiat.selectedCurrency.symbol)
        }
        let free = WalletConfiguration.with(appConfiguration: context.appConfiguration).transferGaslessDailyLimit
        update(.record(["rate": .string(rate), "freeTransfers": .int(Int(free))]))
        return {}
    }
    libraries.implementAction("wallet.openUrl") { args, _ in
        environment.openExternalURL(args[0].text)
    }
    return libraries
}

let walletInfoMedia: LoomNativeControlFactory = { element, _ in
    guard element.style.image.hasPrefix("walletDiamond:") else { return nil }
    return WalletInfoDiamondControl()
}

private final class WalletInfoDiamondControl: LoomNativeControl {
    #if arch(arm64)
    private let diamond = WalletInfoDiamondView(frame: NSZeroRect)
    private var lightBackground: Bool?
    #else
    private let diamond = WalletDiamondHeroView(frame: NSZeroRect)
    #endif

    var view: NSView { diamond }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        #if arch(arm64)
        guard lightBackground != !theme.isDark else { return }
        lightBackground = !theme.isDark
        diamond.update(lightBackground: !theme.isDark)
        #else
        if !diamond.isActive {
            diamond.isActive = true
        }
        #endif
    }

    func frame(for rect: CGRect) -> CGRect {
        #if arch(arm64)
        return CGRect(x: rect.minX, y: rect.midY - walletInfoDiamondHeight / 2, width: rect.width, height: walletInfoDiamondHeight)
        #else
        return CGRect(x: rect.minX + floor((rect.width - rect.height) / 2), y: rect.minY, width: rect.height, height: rect.height)
        #endif
    }
}
