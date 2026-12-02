import Cocoa
import LoomCore
import LoomUI
import TelegramTheme
import TGUIKit

struct ChatListStateCaption {
    enum Style {
        case empty
        case loading
    }

    let layout: LoomHostTextLayout
    let spoken: String

    init?(text: String, width: CGFloat, appearance: TelegramPresentationTheme, style: Style) {
        let attributed: NSMutableAttributedString
        switch style {
        case .empty:
            let body = NSFont.normal(.title)
            let emphasis = NSFont.medium(.title)
            attributed = NSMutableAttributedString(attributedString: parseMarkdownIntoAttributedString(text, attributes: MarkdownAttributes(
                body: MarkdownAttributeSet(font: body, textColor: appearance.colors.text),
                bold: MarkdownAttributeSet(font: emphasis, textColor: appearance.colors.text),
                link: MarkdownAttributeSet(font: body, textColor: appearance.colors.link),
                linkAttribute: { (NSAttributedString.Key.link.rawValue, $0) }
            )))
            attributed.detectBoldColorInString(with: emphasis)
        case .loading:
            attributed = NSMutableAttributedString(attributedString: .initialize(string: text, color: appearance.colors.text, font: .normal(.text)))
            attributed.detectBoldColorInString(with: .medium(.text))
        }

        guard let measured = TextSystem.shapeAttributedText(attributed, maxWidth: width - 40, alignment: .center) else { return nil }
        var links: [(range: NSRange, target: String)] = []
        attributed.enumerateAttribute(.link, in: attributed.range) { value, range, _ in
            if let target = value as? String { links.append((range, target)) }
        }
        if links.isEmpty {
            layout = measured
        } else {
            guard let linked = LoomHostTextLayout(lines: measured.lines, origins: measured.origins, size: measured.size, lineHeight: measured.lineHeight,
                                                  string: attributed, paletteIdentity: measured.paletteIdentity, supported: true, links: links) else { return nil }
            layout = linked
        }
        spoken = TGUIKitAccessibility.trimmingTrailingChevron(TGUIKitAccessibility.spokenText(attributed))
    }
}

final class ChatListStateCaptionPublisher {
    private let registry: LoomHostText
    private let key: String
    private let style: ChatListStateCaption.Style
    private var previous: (text: String, width: CGFloat, theme: TelegramPresentationTheme, record: Value?)?

    init(registry: LoomHostText, key: String, style: ChatListStateCaption.Style) {
        self.registry = registry
        self.key = key
        self.style = style
    }

    func update(text: String?, width: CGFloat, appearance: TelegramPresentationTheme) -> Value? {
        guard let text, width.isFinite, width > 40 else {
            if previous != nil {
                previous = nil
                registry.unregister(key)
            }
            return nil
        }
        if let previous, previous.text == text, previous.width == width, previous.theme === appearance {
            return previous.record
        }
        guard let caption = ChatListStateCaption(text: text, width: width, appearance: appearance, style: style) else {
            registry.unregister(key)
            previous = (text, width, appearance, nil)
            return nil
        }
        let layout = caption.layout
        let generation = registry.register(key, layout.withFixedColors())
        let record: Value = .record([
            "spoken": .string(caption.spoken),
            "hasLinks": .bool(!layout.links.isEmpty),
            "source": .string(text),
            "width": .double(layout.size.width),
            "height": .double(layout.size.height),
            "spans": LoomHostText.spans(id: key, generation: generation, text: layout.string as String),
        ])
        previous = (text, width, appearance, record)
        return record
    }
}
