import Cocoa
import CoreText
import InlineStickerLayer
import LoomCore
import LoomUI
import TelegramCore
import TelegramTheme
import TGUIKit

final class ChatListFolderStripText {
    struct Label {
        let size: CGSize
        let spans: Value
    }

    private struct Emoji: Equatable {
        let range: NSRange
        let id: String
    }

    private struct Entry {
        let text: NSAttributedString
        let emojis: [Emoji]
        let fill: NSColor?
        let label: Label
    }

    let registry = LoomHostText(limit: .max, costLimit: .max, keepsTextForRegistration: true)
    private var entries: [String: Entry] = [:]

    func title(_ value: String, entities: [MessageTextEntity], isPremium: Bool, animatesEmoji: Bool, color: NSColor, id: String) -> Label {
        let attributed = NSMutableAttributedString(string: value, attributes: [.font: NSFont.normal(.text), .foregroundColor: color])
        InlineStickerItem.apply(to: attributed, associatedMedia: [:], entities: entities, isPremium: isPremium)
        var emojis: [Emoji] = []
        attributed.enumerateAttribute(TextInputAttributes.embedded, in: attributed.range) { value, range, _ in
            guard let value, let id = InlineStickerItem.loomEmojiId(value) else { return }
            emojis.append(Emoji(range: range, id: animatesEmoji ? id : id + ":still"))
            attributed.addAttributes([TextInputAttributes.embedded: range.location, .foregroundColor: NSColor.clear], range: range)
        }
        return registered(id: "title." + id, text: attributed, emojis: emojis) {
            let shape = TextSystem.shapeAttributedParagraph(attributed, width: .greatestFiniteMagnitude)
            let lines = shape.lines.map(\.line)
            let origins = shape.lines.map { line in
                CGPoint(x: line.frame.minX + CGFloat(CTLineGetPenOffsetForFlush(line.line, line.flush, Double(shape.size.width))), y: line.frame.minY)
            }
            func layout(emojis: [(range: NSRange, id: String, rect: CGRect)] = []) -> LoomHostTextLayout? {
                LoomHostTextLayout(lines: lines, origins: origins, size: shape.size, lineHeight: shape.lineHeight,
                                   string: attributed, paletteIdentity: 0, supported: true, emojis: emojis)
            }
            guard let base = layout() else { return nil }
            let embedded = emojis.compactMap { emoji -> (NSRange, String, CGRect)? in
                guard let rect = base.embeddedRect(for: emoji.range), rect.width > 10 else { return nil }
                return (emoji.range, emoji.id, rect)
            }
            return embedded.isEmpty ? base : layout(emojis: embedded) ?? base
        }
    }

    func badge(_ value: String, fill: NSColor, ink: NSColor, id: String) -> Label {
        let attributed = NSAttributedString(string: value, attributes: [.font: NSFont.medium(.short), .foregroundColor: ink])
        return registered(id: "badge." + id, text: attributed, fill: fill) {
            guard let ink = TextSystem.shapeAttributedText(attributed, maxWidth: .greatestFiniteMagnitude, alignment: .center, lineLimit: 1) else { return nil }
            let height = ink.size.height + 5
            let size = CGSize(width: max(ink.size.width + 8, height), height: height)
            let bounds = CGRect(origin: .zero, size: size)
            let focus = bounds.focus(ink.size).offsetBy(dx: 0, dy: -1)
            let origins = ink.origins.map { CGPoint(x: $0.x + focus.minX, y: $0.y + focus.minY) }
            let color = fill.cgColor
            let decoration = LoomHostTextDecoration(bounds: bounds) { context, pass, draw in
                context.saveGState()
                if pass == .full {
                    context.setFillColor(color)
                    context.round(size, size.height / 2)
                    context.fill(bounds)
                }
                context.setAllowsFontSmoothing(false)
                context.setShouldSmoothFonts(false)
                draw()
                context.restoreGState()
            }
            return LoomHostTextLayout(lines: ink.lines, origins: origins, size: size, lineHeight: ink.lineHeight,
                                      string: attributed, paletteIdentity: 0, supported: true, decoration: decoration)
        }
    }

    func retain(titles: Set<String>, badges: Set<String>) {
        let wanted = Set(titles.map { "title." + $0 }).union(badges.map { "badge." + $0 })
        for id in Set(entries.keys).subtracting(wanted) {
            entries.removeValue(forKey: id)
            registry.unregister(id)
        }
    }

    private func registered(id: String, text: NSAttributedString, emojis: [Emoji] = [], fill: NSColor? = nil,
                            shape: () -> LoomHostTextLayout?) -> Label {
        if let previous = entries[id], previous.text.isEqual(to: text), previous.emojis == emojis, previous.fill == fill {
            return previous.label
        }
        let label: Label
        if let layout = shape() {
            let generation = registry.register(id, layout.withFixedColors())
            let spans = LoomHostText.spans(id: id, generation: generation, text: layout.string as String)
            label = Label(size: layout.size, spans: spans)
        } else {
            registry.unregister(id)
            label = Label(size: .zero, spans: .list([]))
        }
        entries[id] = Entry(text: NSAttributedString(attributedString: text), emojis: emojis, fill: fill, label: label)
        return label
    }
}
