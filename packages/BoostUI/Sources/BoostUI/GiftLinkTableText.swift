import Cocoa
import LoomCore
import LoomUI
import TelegramTheme
import TGUIKit

final class GiftLinkTableText {
    private struct CachedRow {
        let arguments: [Value]
        let presentation: TelegramPresentationTheme
        let paletteIdentity: Int
        let value: Value
    }

    private enum ValueStyle: String {
        case plain
        case peer
        case reason
        case linkedReason
    }

    private let registry: LoomHostText
    private let paletteIdentity: () -> Int
    private var cache: [String: CachedRow] = [:]

    init(registry: LoomHostText, paletteIdentity: @escaping () -> Int) {
        self.registry = registry
        self.paletteIdentity = paletteIdentity
    }

    func row(_ arguments: [Value]) -> Value {
        guard arguments.count == 7,
              let style = ValueStyle(rawValue: arguments[3].text),
              let viewport = arguments[4].asDouble,
              let column = arguments[5].asDouble,
              viewport.isFinite, column.isFinite else { return .null }
        let id = arguments[0].text
        let appearance = theme
        let paletteIdentity = paletteIdentity()
        if let hit = cache[id], hit.arguments == arguments, hit.presentation === appearance, hit.paletteIdentity == paletteIdentity {
            return hit.value
        }

        let leftText = NSAttributedString.initialize(string: arguments[1].text, color: appearance.colors.text, font: .normal(.text))
        let value = arguments[2].text
        let rightText: NSAttributedString
        switch style {
        case .plain:
            rightText = .initialize(string: value, color: appearance.colors.text, font: .normal(.text))
        case .peer:
            rightText = .initialize(string: value, color: appearance.colors.accentIcon, font: .medium(.text))
        case .reason, .linkedReason:
            rightText = parseMarkdownIntoAttributedString(
                style == .linkedReason ? "[\(value)](message)" : value,
                attributes: MarkdownAttributes(
                    body: .init(font: .medium(.text), textColor: appearance.colors.text),
                    bold: .init(font: .bold(.text), textColor: appearance.colors.text),
                    link: .init(font: .medium(.text), textColor: appearance.colors.accentIcon),
                    linkAttribute: { (NSAttributedString.Key.link.rawValue, $0) }
                )
            )
        }

        let left = shape(leftText, id: "giftLink/\(id)-left", width: CGFloat(viewport) / 1.5 - 40, lineLimit: nil, paletteIdentity: paletteIdentity)
        let avatarWidth: CGFloat = style == .peer ? 25 : 0
        let right = shape(rightText, id: "giftLink/\(id)-right", width: CGFloat(viewport - column - 60) - avatarWidth,
                          lineLimit: style == .plain ? nil : 1, paletteIdentity: paletteIdentity)
        let record: Value = .record([
            "left": left.spans, "leftWidth": .double(left.size.width), "leftHeight": .double(left.size.height),
            "right": right.spans, "rightWidth": .double(right.size.width), "rightHeight": .double(right.size.height),
            "height": .double(left.size.height + 8 + right.size.height),
        ])
        cache[id] = CachedRow(arguments: arguments, presentation: appearance, paletteIdentity: paletteIdentity, value: record)
        return record
    }

    private func shape(_ text: NSAttributedString, id: String, width: CGFloat, lineLimit: Int?, paletteIdentity: Int) -> (spans: Value, size: CGSize) {
        guard let shape = TextSystem.shapeAttributedText(text, maxWidth: max(width, .leastNonzeroMagnitude), alignment: .natural, lineLimit: lineLimit) else {
            registry.unregister(id)
            return (.list([]), .zero)
        }
        let generation = registry.register(id, shape.withPaletteIdentity(paletteIdentity))
        let span: Value = .record(["text": .string(text.string), "host": .string(id), "gen": .int(Int(generation))])
        return (.list([span]), shape.size)
    }
}
