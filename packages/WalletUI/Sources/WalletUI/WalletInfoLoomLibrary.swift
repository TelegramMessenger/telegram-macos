import Cocoa
import TGUIKit
import TelegramTheme
import TelegramContext
import InputDataUI
import WalletContext
import LoomCore
import LoomUI
import LoomTelegram
import LottiePlayer

private let walletInfoAccentIcons = ["Wallet_InfoFast", "Wallet_InfoCheap", "Wallet_InfoVerified", "Wallet_InfoSend", "Wallet_InfoTrade", "Wallet_InfoStore", "Wallet_InfoUseful", "Wallet_InfoHidden", "Wallet_InfoWarning", "Wallet_InfoShield"]
private let walletInfoTextIcons = ["Wallet_InfoAttach", "Wallet_InfoSettings"]

private func walletStakingButtonSymbol(_ symbol: String, fallback: NSImage.Name) -> NSImage? {
    if #available(macOS 11.0, *), let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 17, weight: .regular)) {
        image.isTemplate = true
        return image
    }
    return NSImage(named: fallback)
}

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
        icons["icon.walletTransactionGram"] = NSImage(named: "Wallet_TransactionGram")?.precomposed()
        icons["icon.walletStakingWithdrawal"] = Bundle.module.url(forResource: "WalletStakingWithdrawal", withExtension: "pdf").flatMap { NSImage(contentsOf: $0) }?.precomposed(walletClassicAccent)
        icons["icon.walletStakingMinus"] = walletStakingButtonSymbol("minus.circle.fill", fallback: NSImage.removeTemplateName)?.precomposed(.white)
        icons["icon.walletStakingPlus"] = walletStakingButtonSymbol("plus.circle.fill", fallback: NSImage.addTemplateName)?.precomposed(theme.colors.underSelectedColor)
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
        let unitsPerGram = fiat.selectedRate.flatMap { $0.unitsPerGram.isFinite ? $0.unitsPerGram : nil }
        let free = WalletConfiguration.with(appConfiguration: context.appConfiguration).transferGaslessDailyLimit
        update(.record([
            "unitsPerGram": unitsPerGram.map(Value.double) ?? .null,
            "formattedAmount": .string(unitsPerGram.map { formatFiatValue($0, currencySymbol: "") } ?? ""),
            "currencySymbol": .string(fiat.selectedCurrency.symbol),
            "freeTransfers": .int(Int(free)),
        ]))
        return {}
    }
    libraries.implementAction("wallet.openUrl") { args, _ in
        environment.openExternalURL(args[0].text)
    }
    return libraries
}

let walletInfoMedia: LoomNativeControlFactory = { element, _ in
    if element.style.image == walletStakingOkMedia {
        return WalletStakingOkControl()
    }
    guard element.style.image.hasPrefix("walletDiamond:") else { return nil }
    return WalletInfoDiamondControl()
}

private let walletStakingOkMedia = "walletStakingOk"
private let walletStakingOkSize: CGFloat = 24

private final class WalletStakingOkControl: LoomNativeControl {
    private let player = LottiePlayerView(frame: NSMakeRect(0, 0, walletStakingOkSize, walletStakingOkSize))
    private let data = Bundle.module.url(forResource: "WalletStakingOk", withExtension: "tgs").flatMap { try? Data(contentsOf: $0) }
    private var displayedColor: NSColor?

    init() {
        player.isEventLess = true
    }

    var view: NSView { player }

    func update(_ element: Element, theme loomTheme: LoomTheme, animated: Bool) {
        let color = theme.colors.underSelectedColor
        guard displayedColor != color, let data else { return }
        displayedColor = color
        let policy: LottiePlayPolicy = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? .framesCount(1) : .onceEnd
        player.set(LottieAnimation(compressed: data, key: LottieAnimationEntryKey(key: .bundle("WalletStakingOk"), size: NSMakeSize(walletStakingOkSize, walletStakingOkSize)), cachePurpose: .none, playPolicy: policy, maximumFps: 60, colors: [LottieColor(keyPath: "", color: color)]), reset: true, saveContext: false, animated: false)
    }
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
