import AppKit
import CoreText
import InlineStickerLayer
import LoomCore
import LoomUI
import TGUIKit
import TelegramTheme

struct StarTransactionRightParagraph {
    let layout: LoomHostTextLayout?
    let codeHeaders: [Value]

    init(original: NSAttributedString, text: NSAttributedString, shape: TextSystem.AttributedParagraphShape, quoteData: [TextViewBlockQuoteData],
         links: [(range: NSRange, target: String)]) {
        let blocks = shape.blocks.map { ($0.frame, quoteData[$0.index]) }
        let lines = shape.lines.map(\.line)
        let origins = shape.lines.map { line in
            let pen = CTLineGetPenOffsetForFlush(line.line, line.flush, shape.size.width)
            let rtlInset: CGFloat = line.flush == 1 && blocks.contains { $0.0.contains(line.frame.origin) } ? 28 : 0
            return CGPoint(x: line.frame.minX + pen - rtlInset, y: line.frame.minY)
        }
        let range = NSRange(location: 0, length: text.length)
        let metadataKeys: [NSAttributedString.Key] = [
            .cursor, TextInputAttributes.quote, TextInputAttributes.formattedDate, TextInputAttributes.embedded,
            TextInputAttributes.customEmoji, TextInputAttributes.textMention, TextInputAttributes.textUrl
        ]
        let keys = Set(metadataKeys.map(\.rawValue))

        var spoilers: [(range: NSRange, rect: CGRect)] = []
        var emoji: [(range: NSRange, id: String, rect: CGRect)] = []
        var fills: [(rect: CGRect, color: CGColor)] = []

        var emojiRanges: [(NSRange, String)] = []
        original.enumerateAttribute(TextInputAttributes.embedded, in: range) { value, run, _ in
            guard let value, let id = InlineStickerItem.loomEmojiId(value) else { return }
            emojiRanges.append((run, id))
        }
        if !emojiRanges.isEmpty, let rectLayout = LoomHostTextLayout(lines: lines, origins: origins, size: shape.size,
            lineHeight: shape.lineHeight, string: text, paletteIdentity: 0, supported: true, vouchedKeys: keys) {
            emoji = emojiRanges.compactMap { run, id in
                rectLayout.embeddedRect(for: run).map { (run, "starTx.custom.\(id)", $0) }
            }
        }

        for (line, origin) in zip(shape.lines, origins) {
            guard let valid = line.range.intersection(range), valid.length > 0 else { continue }
            var descent: CGFloat = 0
            var leading: CGFloat = 0
            CTLineGetTypographicBounds(line.line, nil, &descent, &leading)
            original.enumerateAttributes(in: valid) { attrs, run, _ in
                let start = CTLineGetOffsetForStringIndex(line.line, run.location, nil)
                let end = CTLineGetOffsetForStringIndex(line.line, NSMaxRange(run), nil)
                if attrs[TextInputAttributes.spoiler] != nil {
                    let x = min(start, end) + line.frame.minX + (line.flush == 1 ? shape.size.width - line.frame.width : 0)
                    spoilers.append((run, CGRect(x: x, y: origin.y - line.frame.height + 2,
                        width: abs(end - start), height: line.frame.height + ceil(descent - leading))))
                }
                guard attrs[TextInputAttributes.embedded] == nil else { return }
                let strike = attrs[.strikethroughStyle] != nil
                let underline = attrs[.underlineStyle] != nil || attrs[TextInputAttributes.underline] != nil
                guard strike || underline else { return }
                let color = (attrs[.foregroundColor] as? NSColor ?? theme.colors.text).cgColor
                let left = floor(min(start, end)) + origin.x
                let width = ceil(max(start, end)) - floor(min(start, end))
                if strike {
                    let font = (attrs[.font] as? NSFont) ?? .normal(.text)
                    fills.append((CGRect(x: left, y: origin.y - CTFontGetCapHeight(font) / 2, width: width, height: .borderSize), color))
                }
                if underline {
                    fills.append((CGRect(x: left, y: origin.y + 1, width: width, height: .borderSize), color))
                }
            }
        }
        let decoration: LoomHostTextDecoration? = blocks.isEmpty ? nil : LoomHostTextDecoration(bounds: CGRect(origin: .zero, size: shape.size)) { context, pass, draw in
            if pass == .full {
                for (frame, data) in blocks {
                    Self.drawBlock(frame, data: data, in: context)
                }
            }
            draw()
        }
        layout = LoomHostTextLayout(lines: lines, origins: origins, size: shape.size, lineHeight: shape.lineHeight,
            string: text, paletteIdentity: 0, supported: true, links: links, fills: fills, vouchedKeys: keys,
            spoilers: spoilers, spoilerColor: theme.colors.text.cgColor, emojis: emoji, decoration: decoration)
        codeHeaders = shape.blocks.compactMap { block in
            let quote = quoteData[block.index]
            guard quote.header != nil else { return nil }
            return .record([
                "x": .double(block.frame.minX),
                "y": .double(block.frame.minY),
                "width": .double(block.frame.width)
            ])
        }
    }

    private static func drawBlock(_ frame: CGRect, data: TextViewBlockQuoteData, in context: CGContext) {
        let radius: CGFloat = 3
        let background = (data.isCode ? data.colors.tertiary ?? data.colors.main : data.colors.main).withAlphaComponent(data.isCode ? 0.25 : 0.1).cgColor
        context.setFillColor(background)
        context.addPath(CGPath(roundedRect: frame, cornerWidth: radius, cornerHeight: radius, transform: nil))
        context.fillPath()
        if !data.isCode, let icon = NSImage(named: "Icon_Quote")?.precomposed() {
            let size = icon.backingSize
            let rect = CGRect(x: frame.maxX - 4 - size.width, y: frame.minY + 4, width: size.width, height: size.height)
            context.saveGState()
            context.translateBy(x: rect.midX, y: rect.midY)
            context.scaleBy(x: 1, y: -1)
            context.translateBy(x: -rect.midX, y: -rect.midY)
            context.clip(to: rect, mask: icon)
            context.setFillColor(data.colors.main.cgColor)
            context.fill(rect)
            context.restoreGState()
        }
        context.saveGState()
        drawBlockQuoteLine(ctx: context, blockFrame: frame, radius: radius, lineWidth: 3, tintColor: data.colors.main,
            secondaryTintColor: data.colors.secondary, tertiaryTintColor: data.colors.tertiary)
        context.restoreGState()
        if let header = data.header {
            let height: CGFloat = 22
            context.setFillColor(data.colors.main.withAlphaComponent(0.2).cgColor)
            context.drawRoundedRect(rect: CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: height),
                topLeftRadius: radius, topRightRadius: radius)
            header.1.draw(CGRect(x: frame.minX + 8, y: frame.minY + (height - header.0.size.height) / 2 - 1,
                width: header.0.size.width, height: header.0.size.height), in: context,
                backingScaleFactor: max(1, abs(context.ctm.a)), backgroundColor: .clear)
            if let icon = NSImage(named: "Icon_CopyCode")?.precomposed(data.colors.main, flipVertical: true) {
                let size = icon.backingSize
                context.draw(icon, in: CGRect(x: frame.width - size.width - 3, y: frame.minY + (height - size.height) / 2,
                    width: size.width, height: size.height))
            }
        }
    }
}

final class StarTransactionRightTextStore {
    let registry: LoomHostText
    private var publishedIDs: Set<String> = []

    init(registry: LoomHostText = LoomHostText(limit: .max, keepsTextForRegistration: true)) {
        self.registry = registry
    }

    func update(_ entries: [(id: String, layout: LoomHostTextLayout)]) {
        let ids = Set(entries.map(\.id))
        for id in publishedIDs.subtracting(ids) {
            registry.unregister(id)
        }
        for (id, layout) in entries {
            registry.register(id, layout.withFixedColors())
        }
        publishedIDs = ids
    }

    func spans(for id: String) -> Value? {
        guard let entry = registry.entry(id) else { return nil }
        return .list([.record([
            "text": .string(entry.layout.string as String),
            "host": .string(id),
            "gen": .int(Int(entry.generation))
        ])])
    }
}
