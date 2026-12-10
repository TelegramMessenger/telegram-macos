import Cocoa
import TGUIKit
import TelegramTheme
import LoomCore
import LoomUI

@available(macOS 10.15, *)
final class WalletTransactionCollectibleCaptions {
    private let registry: LoomHostText
    private var previous: (captions: Value, width: CGFloat, appearance: Appearance, scale: CGFloat, result: Value)?

    init(registry: LoomHostText) {
        self.registry = registry
    }

    func implement(_ libraries: LoomLibraries) {
        libraries.implement("walletHero.textMetrics") { args in
            guard args.count >= 2, let width = args[1].asDouble else { return .null }
            return self.measure(args[0], width: CGFloat(width))
        }
    }

    private func measure(_ captions: Value, width: CGFloat) -> Value {
        guard case let .record(fields) = captions else { return .null }
        let appearance = appAppearance
        let scale = System.backingScale
        if let previous, previous.captions == captions, previous.width == width, previous.appearance == appearance, previous.scale == scale {
            return previous.result
        }

        let palette = appearance.presentation.colors
        func color(_ token: Value?) -> NSColor {
            switch token?.text {
            case "white": return .white
            case "white@0.6": return NSColor.white.withAlphaComponent(0.6)
            case "secondary": return palette.grayText
            default: return palette.text
            }
        }

        let name = fields["name"]?.text ?? ""
        let measuringTitle = NSMutableAttributedString(attributedString: walletCollectibleNameAttributedString(name, font: .medium(20)))
        if let size = fields["serialSize"]?.asDouble, let range = name.range(of: "#[0-9]+$", options: .regularExpression) {
            measuringTitle.addAttribute(.font, value: NSFont.medium(CGFloat(size)), range: NSRange(range, in: name))
        }
        let titleHeight = WalletDetailsLoomLibrary.measure(measuringTitle, width: width, lineLimit: 2, alignment: .center).size.height

        let title = NSMutableAttributedString()
        for case let .record(span) in fields["title"]?.asList ?? [] {
            let font = NSFont.medium(CGFloat(span["size"]?.asDouble ?? 20))
            title.append(string: span["text"]?.text ?? "", color: color(span["color"]), font: font)
        }

        let subtitle = fields["subtitle"]?.text ?? ""
        let subtitleSize = CGFloat(fields["subtitleSize"]?.asDouble ?? 13)
        let subtitleFont: NSFont = fields["subtitleWeight"]?.text == "medium" ? .medium(subtitleSize) : .normal(subtitleSize)
        let subtitleLines = fields["subtitleLines"]?.asInt
        let subtitleText = NSAttributedString.initialize(string: subtitle, color: color(fields["subtitleColor"]), font: subtitleFont)
        let subtitleHeight = subtitle.isEmpty ? 0 : WalletDetailsLoomLibrary.measure(
            .initialize(string: subtitle, color: .black, font: subtitleFont), width: width, lineLimit: subtitleLines, alignment: .center
        ).size.height

        let description = fields["description"]?.text ?? ""
        let descriptionText = NSAttributedString.initialize(string: description, color: palette.grayText, font: .normal(.text))
        let descriptionHeight = description.isEmpty ? 0 : WalletDetailsLoomLibrary.measure(
            .initialize(string: description, color: .black, font: .normal(.text)), width: width, alignment: .center
        ).size.height

        let titleLayout = WalletDetailsLoomLibrary.shape(title, width: width, lineLimit: 2, alignment: .center)
        let subtitleLayout = subtitle.isEmpty ? nil : WalletDetailsLoomLibrary.shape(subtitleText, width: width, lineLimit: subtitleLines, alignment: .center)
        let descriptionLayout = description.isEmpty ? nil : WalletDetailsLoomLibrary.shape(descriptionText, width: width, alignment: .center)
        let chevron = theme.icons.generalNext.backingSize
        let result = Value.record([
            "scale": .double(Double(scale)),
            "titleHeight": .double(Double(titleHeight)),
            "subtitleTextHeight": .double(Double(subtitleHeight)),
            "descriptionHeight": .double(Double(descriptionHeight)),
            "title": spans(titleLayout, id: "transaction-collectible-title"),
            "subtitleSpans": spans(subtitleLayout, id: "transaction-collectible-subtitle"),
            "descriptionSpans": spans(descriptionLayout, id: "transaction-collectible-description"),
            "subtitleWidth": subtitleLayout.map { .double(Double($0.size.width)) } ?? .null,
            "chevronWidth": .double(Double(chevron.width)),
            "chevronHeight": .double(Double(chevron.height)),
        ])
        previous = (captions, width, appearance, scale, result)
        return result
    }

    private func spans(_ layout: LoomHostTextLayout?, id: String) -> Value {
        guard let layout else {
            registry.unregister(id)
            return .null
        }
        return registry.registerWalletSpans(layout, id: id)
    }
}

@available(macOS 10.15, *)
final class WalletCollectibleTransactionStatusPill: LoomHostedLayer {
    let layer = CALayer()
    private let color: () -> NSColor

    init(color: @escaping () -> NSColor) {
        self.color = color
        layer.cornerCurve = .continuous
        layer.masksToBounds = true
        layer.isOpaque = true
        layer.allowsEdgeAntialiasing = true
        layer.edgeAntialiasingMask = []
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        layer.contentsScale = scale
        layer.backgroundColor = color().cgColor
        layer.cornerRadius = size.height / 2
    }
}
