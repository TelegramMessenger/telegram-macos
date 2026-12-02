import Cocoa
import TGUIKit
import TelegramTheme
import LoomCore
import LoomUI

@available(macOS 10.15, *)
final class WalletTransactionCollectibleCaptions {
    private let registry: LoomHostText
    private var previous: (geometry: Value, appearance: Appearance, scale: CGFloat, result: Value)?

    init(registry: LoomHostText) {
        self.registry = registry
    }

    func apply(to geometry: Value) -> Value {
        guard case let .record(layout) = geometry, let width = layout["textWidth"]?.asDouble else { return geometry }
        let appearance = appAppearance
        let scale = System.backingScale
        if let previous, previous.geometry == geometry, previous.appearance == appearance, previous.scale == scale {
            return previous.result
        }

        let palette = appearance.presentation.colors
        let gift = layout["gift"]?.isTruthy == true
        let pill = layout["pill"]?.isTruthy == true
        let glass = layout["glass"]?.isTruthy == true
        let multiline = layout["multiline"]?.isTruthy == true
        let titleSpans = layout["title"] ?? .list([])
        let title = NSMutableAttributedString()
        for case let .record(span) in titleSpans.asList ?? [] {
            let color: NSColor
            switch span["color"]?.text {
            case "white": color = .white
            case "white@0.6": color = NSColor.white.withAlphaComponent(0.6)
            case "secondary": color = palette.grayText
            default: color = palette.text
            }
            let font = NSFont.medium(CGFloat(span["size"]?.asDouble ?? 20))
            title.append(string: span["text"]?.text ?? "", color: color, font: font)
        }

        let subtitle = layout["subtitle"]?.text ?? ""
        let subtitleColor: NSColor = pill ? .white : gift ? NSColor.white.withAlphaComponent(0.6) : palette.grayText
        let subtitleFont: NSFont = pill ? (glass ? .normal(.short) : .medium(.short)) : .normal(.text)
        let subtitleText = NSAttributedString.initialize(string: subtitle, color: subtitleColor, font: subtitleFont)
        let description = layout["description"]?.text ?? ""
        let descriptionText = NSAttributedString.initialize(string: description, color: palette.grayText, font: .normal(.text))
        let titleLayout = WalletDetailsLoomLibrary.shape(title, width: CGFloat(width), lineLimit: 2, alignment: .center)
        let subtitleLayout = subtitle.isEmpty ? nil : WalletDetailsLoomLibrary.shape(subtitleText, width: CGFloat(width), lineLimit: multiline ? nil : 1, alignment: .center)
        let descriptionLayout = description.isEmpty ? nil : WalletDetailsLoomLibrary.shape(descriptionText, width: CGFloat(width), alignment: .center)
        let chevron = layout["subtitleTap"]?.isTruthy == true ? theme.icons.generalNext.backingSize : .zero

        var fields = layout
        fields["title"] = spans(titleLayout, id: "transaction-collectible-title", fallback: titleSpans)
        fields["titleSpoken"] = .string(TGUIKitAccessibility.spokenText(title))
        fields["subtitleSpoken"] = .string(TGUIKitAccessibility.spokenText(subtitleText))
        fields["descriptionSpoken"] = .string(TGUIKitAccessibility.spokenText(descriptionText))
        fields["subtitleSpans"] = spans(subtitleLayout, id: "transaction-collectible-subtitle", fallback: .list([.record(["text": .string(subtitle)])]))
        fields["chevronWidth"] = .double(Double(chevron.width))
        fields["chevronHeight"] = .double(Double(chevron.height))
        fields["subtitleWidth"] = subtitleLayout.map { .double(Double($0.size.width)) } ?? .null
        fields["descriptionSpans"] = spans(descriptionLayout, id: "transaction-collectible-description", fallback: .list([.record(["text": .string(description)])]))

        let result = Value.record(fields)
        previous = (geometry, appearance, scale, result)
        return result
    }

    private func spans(_ layout: LoomHostTextLayout?, id: String, fallback: Value) -> Value {
        guard let layout else {
            registry.unregister(id)
            return fallback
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
