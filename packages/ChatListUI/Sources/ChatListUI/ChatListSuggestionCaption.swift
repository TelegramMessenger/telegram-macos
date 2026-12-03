import AppKit
import CoreText
import InlineStickerLayer
import InputTextView
import LoomUI
import TelegramTheme
import TGUIKit

enum ChatListSuggestionCaption {
    static func layout(_ text: NSAttributedString, width: CGFloat, lineLimit: Int? = nil) -> LoomHostTextLayout? {
        let content = LoomCaptionContent(text)
        let shape = content.measure(width: width, lineLimit: lineLimit)
        let presentation = LoomCaptionSurface.Presentation()
        presentation.spoilersVisible = true
        let surface = LoomCaptionSurface(content: content, shape: shape, presentation: presentation,
                                         usesNativeBlockArtwork: true, includesLinks: false)
        guard let base = surface.hosted else { return nil }

        let emojis = content.marks.compactMap { marker -> (range: NSRange, id: String, rect: CGRect)? in
            let range = marker.range
            guard let id = InlineStickerItem.loomEmojiId(marker.value), let rect = base.embeddedRect(for: range), rect.width > 10,
                  let line = shape.lines.first(where: { NSIntersectionRange($0.range, range) == range }) else { return nil }
            let inset: CGFloat = line.flush == 1 && shape.blocks.contains(where: { $0.frame.contains(line.frame.origin) }) ? 28 : 0
            return (range, id, rect.offsetBy(dx: inset, dy: 0))
        }
        let tint = emojis.isEmpty || text.length == 0 ? nil :
            (text.attribute(.foregroundColor, at: text.length - 1, effectiveRange: nil) as? NSColor ?? theme.colors.text).cgColor
        let spoilers = spoilerRects(content.spoilers, shape: shape)
        let spoilerColor = spoilers.isEmpty ? nil : theme.colors.text.withAlphaComponent(1).cgColor
        let spoilerMask = spoilers.isEmpty ? nil : CGRect(x: 0, y: 0, width: base.size.width + 4, height: base.size.height + 6)
        return LoomHostTextLayout(lines: base.lines, origins: base.origins, size: base.size, lineHeight: base.lineHeight,
                                  string: content.shaped, paletteIdentity: 0, supported: true, fills: base.fills,
                                  spoilers: spoilers, spoilerColor: spoilerColor, emojis: emojis, decoration: base.decoration,
                                  spoilerMaskBounds: spoilerMask, inlineMediaTint: tint)
    }

    private static func spoilerRects(_ ranges: [NSRange], shape: TextSystem.AttributedParagraphShape) -> [(range: NSRange, rect: CGRect)] {
        guard !ranges.isEmpty else { return [] }
        return shape.lines.flatMap { line in
            let x = line.frame.minX + (line.flush == 1 ? shape.size.width - line.frame.width : 0)
            let y = line.frame.minY - line.frame.height + 2
            var descent: CGFloat = 0
            var leading: CGFloat = 0
            _ = CTLineGetTypographicBounds(line.line, nil, &descent, &leading)
            let height = line.frame.height + ceil(descent - leading)
            return ranges.compactMap { span -> (range: NSRange, rect: CGRect)? in
                let range = NSIntersectionRange(span, line.range)
                guard range.length > 0 else { return nil }
                let start = CTLineGetOffsetForStringIndex(line.line, range.location, nil)
                let end = CTLineGetOffsetForStringIndex(line.line, NSMaxRange(range), nil)
                return (range, CGRect(x: x + min(start, end), y: y, width: abs(end - start), height: height))
            }
        }
    }
}
