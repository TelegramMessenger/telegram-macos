import Cocoa
import CoreText
import InputTextView
import InputView
import InstantPageRendering
import LoomCore
import LoomUI
import Postbox
import TelegramCore
import TelegramUtils

extension NSColor {
    var articleColorString: String {
        String(format: "#%06x", rgb) + "@\(alphaComponent)"
    }

    var articleColor: Value {
        .string(articleColorString)
    }
}

extension CGRect {
    func articleFrame(_ fields: [String: Value] = [:]) -> Value {
        var data = fields
        data["x"] = .double(minX)
        data["y"] = .double(minY)
        data["w"] = .double(width)
        data["h"] = .double(height)
        return .record(data)
    }
}

struct ArticleEmojiInk {
    let rect: CGRect
    let emoji: TextInputTextCustomEmojiAttribute
    let color: NSColor

    func source(_ owner: String, _ index: Int) -> String {
        "\(ArticlePreview.emojiPrefix)\(owner)/\(index)/\(emoji.fileId)/\(color.argb)/\(rect.width)/\(rect.height)"
    }

    static func text(_ item: InstantPageTextItem, theme: InstantPageTheme) -> [ArticleEmojiInk] {
        item.lines.flatMap { line -> [ArticleEmojiInk] in
            let x = item.alignedLineFrame(line).minX
            return line.emojiItems.map {
                ArticleEmojiInk(rect: $0.frame.offsetBy(dx: x, dy: 0), emoji: $0.emoji, color: $0.emoji.color ?? $0.textColor ?? theme.textCategories.paragraph.color)
            }
        }
    }

    static func button(_ attachment: InstantPageInlineButtonAttachment, frame: CGRect, inline: Bool, theme: InstantPageTheme) -> [ArticleEmojiInk] {
        guard !attachment.labelEmojiItems.isEmpty else { return [] }
        let color = instantPageButtonColors(attachment, theme: theme, isInline: inline, isDisabled: false).label
        let origin = instantPageButtonLabelOrigin(attachment: attachment, frame: frame)
        return attachment.labelEmojiItems.map {
            ArticleEmojiInk(rect: $0.frame.offsetBy(dx: origin.x - frame.minX, dy: origin.y - frame.minY), emoji: $0.emoji, color: $0.emoji.color ?? color)
        }
    }
}

struct ArticleMedia {
    let media: Media
    let frame: CGRect
    let index: Int
    let cornerRadius: CGFloat
    let spoiler: Bool
    let isFile: Bool

    init?(_ item: InstantPageV2LaidOutItem) {
        switch item {
        case let .mediaImage(m):
            (media, frame, index, cornerRadius, spoiler, isFile) = (m.media.media, m.frame, m.media.index, m.cornerRadius, m.spoiler, false)
        case let .mediaVideo(m):
            (media, frame, index, cornerRadius, spoiler, isFile) = (m.media.media, m.frame, m.media.index, m.cornerRadius, m.spoiler, m.isFile)
        case let .mediaMap(m):
            (media, frame, index, cornerRadius, spoiler, isFile) = (m.media.media, m.frame, m.media.index, m.cornerRadius, false, false)
        default:
            return nil
        }
    }
}

extension InstantPageTextLine {
    func pointerSpan(_ link: NSRange, in string: InstantPageText) -> (x: CGFloat, width: CGFloat) {
        let text = string.string as NSString, end = NSMaxRange(range)
        let continues = NSMaxRange(link) == end && end < string.length && string.span(at: end)?.url != nil
        func edge(_ index: Int) -> CGFloat {
            let offset = CTLineGetOffsetForStringIndex(line, index, nil)
            guard index > range.location else { return offset }
            let previous = text.rangeOfComposedCharacterSequence(at: index - 1).location
            return (offset + CTLineGetOffsetForStringIndex(line, previous, nil)) / 2
        }
        let a = edge(link.location), b = continues && !isRTL ? frame.width : edge(NSMaxRange(link))
        return (min(a, b), abs(b - a))
    }

    func links(in text: InstantPageText) -> [(range: NSRange, item: InstantPageUrlItem)] {
        var found: [(range: NSRange, item: InstantPageUrlItem)] = []
        text.links(in: range) { item, range in found.append((range, item)) }
        return found
    }
}

extension InstantPageTextItem {
    func selectionRange(line: InstantPageTextLine, x: CGFloat, byWord: Bool) -> NSRange? {
        guard byWord else { return text.length > 0 ? NSRange(location: 0, length: text.length) : nil }
        let text = self.text.string as NSString
        let index = CTLineGetStringIndexForPosition(line.line, CGPoint(x: x, y: 0))
        func isWord(_ i: Int) -> Bool {
            guard i >= 0, i < text.length else { return false }
            let tidy = text.substring(with: NSRange(location: i, length: 1)).trimmingCharacters(in: .alphanumerics)
            return tidy.isEmpty || tidy == "_" || tidy == "\u{FFFD}"
        }
        guard isWord(index) else { return nil }
        var lower = index, upper = index
        while isWord(lower - 1) { lower -= 1 }
        while isWord(upper + 1) { upper += 1 }
        return NSRange(location: lower, length: upper - lower + 1)
    }

    func select(_ range: NSRange) {
        for line in lines {
            let part = NSIntersectionRange(line.range, range)
            guard part.length > 0 else {
                line.selectRect = .zero
                continue
            }
            let start = CTLineGetOffsetForStringIndex(line.line, part.location, nil)
            let end = CTLineGetOffsetForStringIndex(line.line, NSMaxRange(part), nil)
            let frame = alignedLineFrame(line)
            line.selectRect = CGRect(x: frame.minX + start, y: frame.minY - 2, width: end - start, height: frame.height + 6)
        }
    }
}

extension InstantPageV2Layout {
    func forEachVisibleText(_ body: (InstantPageTextItem) -> Void) {
        for item in items {
            switch item {
            case let .text(b): body(b.textItem)
            case let .codeBlock(b): body(b.textItem)
            case let .details(b):
                body(b.titleTextItem)
                if b.isExpanded { b.innerLayout?.forEachVisibleText(body) }
            case let .table(b): ([b.titleSubLayout] + b.cells.map(\.subLayout)).forEach { $0?.forEachVisibleText(body) }
            default: break
            }
        }
    }

    func anchors(origin: CGPoint = .zero, table: Int? = nil, visible: Bool = true, scrollsTables: Bool = true) -> [Value] {
        var found: [Value] = []
        var tables = 0
        func add(_ name: String, _ rect: CGRect, _ text: InstantPageTextItem? = nil) {
            found.append(.record(["name": .string(name), "rect": visible ? rect.offsetBy(dx: origin.x, dy: origin.y).articleFrame() : .null,
                                  "table": table.map { .int($0) } ?? .null, "text": text.map { .string($0.text.string) } ?? .null]))
        }
        for (index, item) in items.enumerated() {
            switch item {
            case let .anchor(b):
                let next = items.indices.contains(index + 1) ? items[index + 1].frame : nil
                add(b.name, next ?? CGRect(x: 0, y: b.frame.minY, width: contentSize.width, height: max(b.frame.height, 24)))
            case let .text(b):
                b.textItem.anchors.keys.forEach { add($0, b.frame, b.textItem) }
            case let .codeBlock(b):
                b.textItem.anchors.keys.forEach { add($0, b.frame, b.textItem) }
            case let .details(b):
                b.titleTextItem.anchors.keys.forEach { add($0, b.titleFrame.offsetBy(dx: b.frame.minX, dy: b.frame.minY), b.titleTextItem) }
                let body = CGPoint(x: origin.x + b.frame.minX, y: origin.y + b.frame.minY + b.titleFrame.maxY)
                found += b.innerLayout?.anchors(origin: body, table: table, visible: visible && b.isExpanded, scrollsTables: false) ?? []
            case let .table(b):
                let corner = CGPoint(x: origin.x + b.frame.minX, y: origin.y + b.frame.minY)
                let title = b.titleFrame ?? .zero
                found += b.titleSubLayout?.anchors(origin: CGPoint(x: corner.x + title.minX, y: corner.y + title.minY), table: table, visible: visible, scrollsTables: false) ?? []
                for cell in b.cells {
                    let place = CGPoint(x: corner.x + cell.frame.minX, y: corner.y + title.height + cell.frame.minY)
                    found += cell.subLayout?.anchors(origin: place, table: table ?? (scrollsTables ? tables : nil), visible: visible, scrollsTables: false) ?? []
                }
                tables += 1
            default:
                break
            }
        }
        return found
    }

    func blocks(theme: InstantPageTheme, formula: (NSImage) -> String) -> (blocks: [Value], tables: [Value]) {
        var blocks: [Value] = []
        var tables: [Value] = []
        for (index, item) in items.enumerated() {
            let fields: [String: Value]
            switch item {
            case let .codeBlock(b):
                fields = ["kind": "code", "index": .int(index), "fill": b.backgroundColor.articleColor, "radius": .double(b.cornerRadius),
                          "ink": b.headerColor.articleColor, "header": b.headerText.map(Value.string) ?? .null, "headerHeight": .double(b.headerHeight)]
            case let .divider(b):
                fields = ["kind": "divider", "ink": b.color.articleColor]
            case let .listMarker(b):
                switch b.kind {
                case .bullet: fields = ["kind": "bullet", "ink": b.color.articleColor]
                case let .number(text): fields = ["kind": "number", "ink": b.color.articleColor, "text": .string(text)]
                case let .checklist(checked, colors):
                    fields = ["kind": "check", "checked": .bool(checked), "fill": colors.background.articleColor,
                              "ink": colors.foreground.articleColor, "border": colors.border.articleColor]
                }
            case let .blockQuoteBar(b):
                fields = ["kind": "bar", "ink": b.color.articleColor, "radius": .double(b.cornerRadius)]
            case let .blockQuoteDecoration(b):
                fields = ["kind": "quote", "ink": b.color.articleColor, "bar": .double(b.barWidth), "rtl": .bool(b.rtl),
                          "icon": .bool(b.drawsIcon), "radius": .double(b.backgroundCornerRadius), "index": b.disclosure.map { .int($0.index) } ?? .null,
                          "expanded": b.disclosure.map { .bool($0.isExpanded) } ?? .null]
            case let .shape(b):
                switch b.kind {
                case let .roundedRect(radius): fields = ["kind": "rect", "ink": b.color.articleColor, "radius": .double(radius)]
                case .line: fields = ["kind": "line", "ink": b.color.articleColor]
                }
            case let .pullQuoteMark(b):
                fields = ["kind": "mark", "ink": b.color.articleColor, "open": .bool(b.kind == .open)]
            case let .details(b):
                fields = ["kind": "details", "index": .int(b.index), "title": b.titleFrame.articleFrame(), "inset": .double(b.sideInset),
                          "expanded": .bool(b.isExpanded), "rtl": .bool(b.rtl), "ink": theme.textCategories.paragraph.color.articleColor]
            case let .mediaPlaceholder(b):
                fields = ["kind": "media", "radius": .double(b.cornerRadius), "slides": .bool(!b.slideshowMedias.isEmpty)]
            case let .mediaVideo(b):
                let file = b.media.media as? TelegramMediaFile
                fields = ["kind": "media", "file": .bool(b.isFile), "music": .bool(file?.isMusicFile == true), "voice": .bool(file?.isVoice == true)]
            case .mediaImage, .mediaMap:
                fields = ["kind": "media"]
            case let .table(t):
                let cells: [Value] = t.cells.map { $0.frame.articleFrame(["fill": $0.backgroundColor?.articleColor ?? .null]) }
                let lines: [Value] = (t.horizontalLines + t.verticalLines).map { $0.articleFrame() }
                let title: Value = t.titleFrame?.articleFrame() ?? .null
                let table: [String: Value] = [
                    "index": .int(tables.count), "title": title, "titleHeight": .double(Double(t.titleFrame?.height ?? 0)),
                    "scrolls": .bool(t.isHorizontallyScrollable), "outer": t.outerFrame.articleFrame(), "contentWidth": .double(t.contentSize.width),
                    "radius": .double(t.outerCornerRadius), "bordered": .bool(t.bordered), "ink": t.borderColor.articleColor,
                    "cells": .list(cells), "lines": .list(lines)
                ]
                tables.append(t.frame.articleFrame(table))
                continue
            case let .formula(b):
                fields = ["kind": "formula", "index": .int(index), "image": .string(formula(b.attachment.rendered.image)),
                          "placement": b.imageFrame.articleFrame(), "clip": .bool(b.isScrollable)]
            case .text, .unsupported, .buttonRow, .anchor: continue
            }
            blocks.append(item.frame.articleFrame(fields))
        }
        return (blocks, tables)
    }

    var attachments: [Value] {
        var found: [Value] = []
        for (index, item) in items.enumerated() {
            if case let .mediaPlaceholder(b) = item, let key = b.slideshowMedias.first?.index {
                found.append(b.frame.articleFrame(["key": .string("slides.\(key)"), "index": .int(index), "radius": .double(b.cornerRadius)]))
            } else if let media = ArticleMedia(item) {
                found.append(media.frame.articleFrame(["key": .string("media.\(media.index)"), "index": .int(index),
                                                       "radius": .double(media.cornerRadius), "spoiler": .bool(media.spoiler)]))
            }
        }
        return found
    }
}
