import Cocoa
import CoreText
import TGUIKit
import TelegramTheme
import WalletContext
import LoomCore
import LoomUI
import LoomTelegram

@available(macOS 10.15, *)
final class WalletAmountHeroLoom {
    private struct StatusOrigin {
        var separatorX: CGFloat = 0
        var labelX: CGFloat = 0
        var y: CGFloat = 0

        var record: Value {
            .record(["separatorX": .double(separatorX), "labelX": .double(labelX), "y": .double(y)])
        }
    }

    private weak var diamond: WalletAmountDiamondControl?
    let hostTextRegistry = LoomHostText(limit: 16, keepsTextForRegistration: true)
    private var previousHero: (arguments: [Value], scale: CGFloat, record: Value)?
    private var statusOrigin = StatusOrigin()

    func implement(_ libraries: LoomLibraries) {
        libraries.implement("walletAmount.hero") { [weak self] args in
            self?.preparedHero(args) ?? .null
        }
    }

    private func preparedHero(_ args: [Value]) -> Value {
        let scale = System.backingScale
        if let previousHero, previousHero.arguments == args, previousHero.scale == scale {
            return previousHero.record
        }
        let record = Self.hero(args, hostTextRegistry: hostTextRegistry, scale: scale, statusOrigin: &statusOrigin)
        previousHero = (args, scale, record)
        return record
    }

    var media: LoomNativeControlFactory {
        return { [weak self] element, _ in
            guard let self, element.style.image == "walletAmount.diamond" else { return nil }
            let control = WalletAmountDiamondControl(frame: NSMakeRect(0, 0, 110, 110))
            self.diamond = control
            return control
        }
    }

    func register(_ pipeline: LoomImagePipeline) {
        pipeline.register("walletAmount:") { name, _, _, deliver in
            deliver(name == "walletAmount:usdt" ? WalletAmountHeroLoom.usdtImage() : nil, true)
            return nil
        }
    }

    var images: LoomImageSource {
        let pipeline = LoomImagePipeline()
        register(pipeline)
        return pipeline
    }

    #if arch(arm64)
    func takeTransferDiamond() -> WalletSendTransferAnimationSource? {
        return diamond?.takeTransferDiamond()
    }
    #endif

    private static let heroSide: CGFloat = 110
    private static let heroTop: CGFloat = 110 - 22 - 14
    private static let plainTop: CGFloat = 16
    private static let integralSize: CGFloat = 48
    private static let fractionalSize: CGFloat = 32

    private static func usdtImage() -> CGImage? {
        guard let image = NSImage(named: "Wallet_TransactionUsdtLarge")?.copy() as? NSImage else {
            return nil
        }
        let aspect = image.size.height > 0 ? image.size.width / image.size.height : 1
        image.size = NSMakeSize(floor(heroSide * aspect), heroSide)
        return image.precomposed()
    }

    private static func roundedFont(_ size: CGFloat) -> NSFont {
        let base = NSFont.themed(size, weight: .bold)
        if let descriptor = base.fontDescriptor.withDesign(.rounded), let font = NSFont(descriptor: descriptor, size: size) {
            return font
        }
        return base
    }

    private static func tokenAmountText(_ value: UInt64, decimalDigits: Int) -> String {
        let decimalSeparator = Locale.current.decimalSeparator ?? "."
        var digits = String(value)
        while digits.count <= decimalDigits {
            digits.insert("0", at: digits.startIndex)
        }
        let fractionStart = digits.index(digits.endIndex, offsetBy: -decimalDigits)
        var result = String(digits[..<fractionStart])
        var fractionalPart = String(digits[fractionStart...])
        while fractionalPart.last == "0" {
            fractionalPart.removeLast()
        }
        if !fractionalPart.isEmpty {
            result.append(decimalSeparator)
            result.append(fractionalPart)
        }
        return result
    }

    private static func attributed(_ amount: String, amountInk: NSColor, currency: String, currencyInk: NSColor, integral: CGFloat, fractional: CGFloat) -> NSAttributedString {
        let result = NSMutableAttributedString()
        result.append(tonAmountAttributedString(amount, integralFont: roundedFont(integral), fractionalFont: roundedFont(fractional), color: amountInk))
        result.append(.initialize(string: " " + currency, color: currencyInk, font: roundedFont(fractional)))
        return result
    }

    private static func spans(_ amount: String, currency: String, integral: CGFloat, fractional: CGFloat, color: String, currencyColor: String) -> [Value] {
        func span(_ text: String, _ size: CGFloat, _ color: String) -> Value {
            return .record(["text": .string(text), "size": .double(Double(size)), "weight": .string("bold"), "rounded": .bool(true), "color": .string(color)])
        }
        var out: [Value] = []
        if let range = amount.range(of: walletDecimalSeparator) {
            out.append(span(String(amount[..<range.lowerBound]), integral, color))
            out.append(span(String(amount[range.lowerBound...]), fractional, color))
        } else {
            out.append(span(amount, integral, color))
        }
        out.append(span(" " + currency, fractional, currencyColor))
        return out
    }

    private static func singleLineLayout(_ text: NSAttributedString, width: CGFloat = .greatestFiniteMagnitude) -> LoomHostTextLayout? {
        let shapingWidth = min(width, CGFloat.greatestFiniteMagnitude)
        return TextSystem.shapeAttributedText(text, maxWidth: shapingWidth, alignment: .natural, lineLimit: 1)
    }

    private static func hostedSpans(_ layout: LoomHostTextLayout?, id: String, registry: LoomHostText?) -> Value? {
        guard let layout, let registry else { return nil }
        return registry.registerWalletSpans(layout, id: id)
    }

    static func hero(_ args: [Value], hostTextRegistry: LoomHostText? = nil) -> Value {
        var statusOrigin = StatusOrigin()
        return hero(args, hostTextRegistry: hostTextRegistry, scale: System.backingScale, statusOrigin: &statusOrigin)
    }

    private static func hero(_ args: [Value], hostTextRegistry: LoomHostText?, scale: CGFloat, statusOrigin: inout StatusOrigin) -> Value {
        guard args.count >= 2, case let .record(r) = args[0], let width = args[1].asDouble else { return .null }
        let labels = args.count > 2 ? (args[2].asList ?? []).map(\.text) : []
        func label(_ i: Int) -> String { i < labels.count ? labels[i] : "" }
        let digits = (r["amount"]?.text ?? "0").filter { $0.isNumber }
        let magnitude = UInt64(digits) ?? 0
        let usdt = r["currency"]?.text == "usdt"
        let direction = r["direction"]?.text ?? "unknown"
        let pending = r["pending"]?.isTruthy ?? false
        let failed = r["failed"]?.isTruthy ?? false
        let showsHero = r["showsHero"].map { $0.isTruthy } ?? true
        let fiatValue = r["fiat"].flatMap { $0 == .null ? nil : $0.text }

        let formatted = usdt ? tokenAmountText(magnitude, decimalDigits: 6) : formatTonAmountText(Int64(clamping: magnitude), maxDecimalPositions: r["gramDigits"]?.asInt)
        let currency = usdt ? label(1) : label(0)
        let palette = theme.colors
        let amountText: String
        var color: String
        var amountInk: NSColor
        switch direction {
        case "incoming":
            amountText = "+" + formatted
            color = usdt ? "#0B9696" : "green"
            amountInk = usdt ? NSColor(rgb: 0x0B9696) : palette.greenUI
        case "outgoing":
            amountText = "–" + formatted
            color = "text"
            amountInk = palette.text
        default:
            amountText = formatted
            color = "text"
            amountInk = palette.text
        }
        if pending {
            color = "secondary"
            amountInk = palette.grayText
        }
        var currencyColor = usdt ? "accent" : "#0088ff|#30A1F5"
        var currencyInk = usdt ? walletClassicAccent : walletGramColor(for: palette)
        if pending {
            currencyColor = usdt ? "accent@0.5" : "#0088ff@0.5|#30A1F5@0.5"
            currencyInk = currencyInk.withAlphaComponent(0.5)
        }

        let available = max(80, CGFloat(width) - 60)
        var integral = integralSize
        var fractional = fractionalSize
        let standard = attributed(amountText, amountInk: amountInk, currency: currency, currencyInk: currencyInk, integral: integral, fractional: fractional)
        let standardWidth = singleLineLayout(standard)?.size.width ?? 0
        var amount = standard
        if standardWidth > available {
            let scale = available / standardWidth
            integral = max(22, floor(integralSize * scale))
            fractional = max(15, floor(fractionalSize * scale))
            amount = attributed(amountText, amountInk: amountInk, currency: currency, currencyInk: currencyInk, integral: integral, fractional: fractional)
        }
        let amountLayout = singleLineLayout(amount, width: available)?.withRollSource(amount)

        let fiat = fiatValue ?? (pending ? "—" : nil)
        let status = failed ? label(3) : pending ? label(2) : ""
        let hero = showsHero ? (usdt ? "usdt" : "diamond") : ""
        let amountY = hero.isEmpty ? plainTop : heroTop
        var height = amountY + (amountLayout?.size.height ?? 0)
        let fiatY = height + 1
        var fiatLayout: LoomHostTextLayout?
        if let fiat {
            let text = NSAttributedString.initialize(string: fiat, color: palette.grayText, font: .normal(15))
            fiatLayout = singleLineLayout(text)?.withRollSource(text)
            height += 1 + (fiatLayout?.size.height ?? 0)
        }
        height += 8
        let spoken = amountText + " " + currency
        let value = [fiat ?? "", status].filter { !$0.isEmpty }.joined(separator: ", ")
        let standardSpans: Value = .list(spans(amountText, currency: currency, integral: integral, fractional: fractional, color: color, currencyColor: currencyColor))
        var record: LoomRecord = [
            "hero": .string(hero),
            "pending": .bool(pending),
            "amount": hostedSpans(amountLayout, id: "amount", registry: hostTextRegistry) ?? standardSpans,
            "amountFontSize": .double(Double(integral)),
            "amountMax": .double(Double(available)),
            "amountY": .double(Double(amountY)),
            "fiat": .string(fiat ?? ""),
            "fiatY": .double(Double(fiatY)),
            "status": .string(status),
            "statusColor": .string(failed ? "red" : "accent"),
            "height": .double(Double(height)),
            "label": .string(spoken),
            "value": .string(value),
        ]
        if let hostTextRegistry {
            record["hasFiatLine"] = .bool(fiat != nil)
            record["fiatSpans"] = hostedSpans(fiatLayout, id: "fiat", registry: hostTextRegistry)
        }
        if let hostTextRegistry, !status.isEmpty {
            let dot = singleLineLayout(.initialize(string: "•", color: palette.grayText, font: .normal(15)))
            let label = singleLineLayout(.initialize(string: status, color: failed ? palette.redUI : walletClassicAccent, font: .normal(15)))
            record["dotSpans"] = hostedSpans(dot, id: "dot", registry: hostTextRegistry)
            record["statusSpans"] = hostedSpans(label, id: "status", registry: hostTextRegistry)
            if fiat != nil {
                let fiatWidth = fiatLayout?.size.width ?? 0
                let dotWidth = dot?.size.width ?? 0
                let totalWidth = fiatWidth + 6 + dotWidth + 4 + (label?.size.width ?? 0)
                let separatorX = floorToScreenPixels(scale, (CGFloat(width) - totalWidth) / 2) + fiatWidth + 6
                statusOrigin = StatusOrigin(separatorX: separatorX, labelX: separatorX + dotWidth + 4, y: fiatY)
            } else {
                record["statusOrigin"] = statusOrigin.record
            }
        }
        return .record(record)
    }
}

@available(macOS 10.15, *)
final class WalletAmountDiamondControl: View, LoomNativeControl {
    private let hero = WalletDiamondHeroView(frame: NSMakeRect(0, 0, 110, 110))
    private var activated = false

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        hero.setAccessibilityElement(false)
        addSubview(hero)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    var view: NSView { self }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        let opacity = Float(element.style.opacity)
        if layer?.opacity != opacity {
            layer?.opacity = opacity
        }
    }

    override func layout() {
        super.layout()
        hero.frame = bounds
        if !activated, bounds.width > 0, bounds.height > 0 {
            activated = true
            hero.isActive = true
        }
    }

    #if arch(arm64)
    func takeTransferDiamond() -> WalletSendTransferAnimationSource? {
        return hero.takeTransferDiamond()
    }
    #endif
}
