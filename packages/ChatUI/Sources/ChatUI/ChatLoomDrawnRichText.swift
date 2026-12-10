import Cocoa
import CoreText
import InAppSettings
import InlineStickerLayer
import InstantPageRendering
import LoomCore
import LoomUI
import MessageUtils
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramMediaResources
import TelegramMediaUtils
import TelegramTheme
import HostedRows
import TGUIKit

final class ChatLoomDrawnRichTextHost {
    struct Link {
        let item: InstantPageUrlItem
        let displayed: String

        var type: LinkType {
            if item.url.hasPrefix("@") || item.url.hasPrefix("tg://user?id=") { return .username }
            if item.url.hasPrefix("#") || item.url.hasPrefix("$") { return .hashtag }
            if item.url.hasPrefix("/") { return .command }
            if item.url.hasPrefix("mailto:") { return .email }
            return .plain
        }

        var copyText: String {
            if item.tonAddress != nil || item.url.hasPrefix("tg://user?id=") { return displayed }
            if item.url.hasPrefix("mailto:") { return String(item.url.dropFirst("mailto:".count)) }
            if item.url.hasPrefix("tel:") { return String(item.url.dropFirst("tel:".count)) }
            return item.url
        }
    }

    typealias Emoji = (range: NSRange, id: String, rect: CGRect)
    typealias Spoiler = (range: NSRange, rect: CGRect)

    final class Entry {
        let lines: [CTLine]
        let origins: [CGPoint]
        let size: CGSize
        let lineHeight: CGFloat
        let string: NSAttributedString
        let fills: [(rect: CGRect, color: CGColor)]
        let links: [(range: NSRange, value: InstantPageUrlItem)]
        let emojis: [Emoji]
        let spoilers: [Spoiler]
        let spoilerColor: CGColor?
        let onSpoilerReveal: (() -> Void)?
        let vouchedKeys: Set<String>
        let smooth: Bool
        var isListMarker = false
        var isSelectable = true
        var excludedRects: [CGRect] = []

        init(lines: [CTLine], origins: [CGPoint], size: CGSize, lineHeight: CGFloat, string: NSAttributedString,
             fills: [(rect: CGRect, color: CGColor)] = [], links: [(range: NSRange, value: InstantPageUrlItem)] = [],
             emojis: [Emoji] = [], spoilers: [Spoiler] = [], spoilerColor: CGColor? = nil,
             onSpoilerReveal: (() -> Void)? = nil, smooth: Bool = false) {
            self.smooth = smooth
            self.lines = lines
            self.origins = origins
            self.size = CGSize(width: max(1, ceil(size.width)), height: max(1, ceil(size.height)))
            self.lineHeight = lineHeight
            self.string = string
            self.fills = fills
            self.links = links
            self.emojis = emojis
            self.spoilers = spoilers
            self.spoilerColor = spoilerColor
            self.onSpoilerReveal = onSpoilerReveal
            var keys: Set<String> = []
            string.enumerateAttributes(in: NSRange(location: 0, length: string.length), options: .longestEffectiveRangeNotRequired) { attributes, _, _ in
                for key in attributes.keys { keys.insert(key.rawValue) }
            }
            for line in lines {
                for run in line.chatGlyphRuns {
                    for case let key as String in (CTRunGetAttributes(run) as NSDictionary).allKeys { keys.insert(key) }
                }
            }
            self.vouchedKeys = keys
        }

        func link(at point: CGPoint) -> (Link, NSRange, CGRect)? {
            guard !links.isEmpty else { return nil }
            for (line, origin) in zip(lines, origins) {
                var ascent: CGFloat = 0, descent: CGFloat = 0
                let width = CTLineGetTypographicBounds(line, &ascent, &descent, nil)
                let lineFrame = CGRect(x: origin.x, y: origin.y - ascent, width: CGFloat(width), height: ascent + descent)
                guard lineFrame.contains(point) else { continue }
                let range = CTLineGetStringRange(line)
                let lineRange = NSRange(location: range.location, length: range.length)
                for link in links {
                    let range = NSIntersectionRange(link.range, lineRange)
                    guard range.length > 0 else { continue }
                    let start = CTLineGetOffsetForStringIndex(line, range.location, nil)
                    let end = CTLineGetOffsetForStringIndex(line, NSMaxRange(range), nil)
                    let rect = CGRect(x: origin.x + min(start, end), y: lineFrame.minY, width: abs(end - start), height: lineFrame.height)
                    guard rect.contains(point) else { continue }
                    let displayed = (string.string as NSString).substring(with: link.range)
                    return (Link(item: link.value, displayed: displayed), link.range, rect)
                }
            }
            return nil
        }

        func host(id: String, palette: Int, layout: TextViewLayout) -> (layout: LoomHostTextLayout, links: [String: ChatLoomTextBubble.Link])? {
            var ranges: [(range: NSRange, target: String)] = []
            var values: [String: ChatLoomTextBubble.Link] = [:]
            for link in links {
                let target = "\(id)#\(ranges.count)"
                ranges.append((link.range, target))
                values[target] = ChatLoomTextBubble.Link(value: link.value, range: link.range, layout: layout)
            }
            guard lineHeight.isFinite, lineHeight > 0, lines.count == origins.count,
                  origins.allSatisfy({ $0.x.isFinite && $0.y.isFinite }),
                  let host = LoomHostTextLayout(lines: lines, origins: origins, size: size, lineHeight: lineHeight, string: string,
                                                paletteIdentity: palette, supported: true, links: ranges, fills: fills,
                                                backgroundFills: [], vouchedKeys: vouchedKeys, spoilers: spoilers,
                                                spoilerColor: spoilerColor, emojis: emojis, onSpoilerReveal: onSpoilerReveal) else { return nil }
            return (host, values)
        }
    }

    private static let table = NSMapTable<TextViewLayout, Entry>(keyOptions: [.weakMemory, .objectPointerPersonality], valueOptions: .strongMemory)

    private static let probe = TextViewLayout(NSAttributedString())

    static func placeholder(_ entry: Entry) -> TextViewLayout? {
        guard entry.host(id: "probe", palette: 0, layout: probe) != nil else { return nil }
        let layout = TextViewLayout(NSAttributedString(string: "\u{200B}"), maximumNumberOfLines: 1)
        layout.measure(width: .greatestFiniteMagnitude)
        table.setObject(entry, forKey: layout)
        return layout
    }

    static func entry(_ layout: TextViewLayout) -> Entry? {
        table.object(forKey: layout)
    }

    static func prebuilt(_ layout: TextViewLayout, id: String, palette: Int) -> (layout: LoomHostTextLayout, links: [String: ChatLoomTextBubble.Link])? {
        entry(layout)?.host(id: id, palette: palette, layout: layout)
    }
}

enum ChatLoomDrawnRichTextImages {
    private static var cache: [String: CGImage] = [:]
    private static let lock = NSLock()
    static let limit = 128

    private static func cached(_ key: String, _ make: () -> CGImage?) -> CGImage? {
        lock.lock()
        let hit = cache[key]
        lock.unlock()
        if let hit { return hit }
        guard let image = make() else { return nil }
        lock.lock()
        defer { lock.unlock() }
        if cache.count >= limit { cache.removeAll(keepingCapacity: true) }
        cache[key] = image
        return image
    }

    static func named(_ name: String, color: NSColor) -> CGImage? {
        cached("n|\(name)|\(color.argb)|\(System.backingScale)") {
            NSImage(named: name)?.precomposed(color)
        }
    }

    static func tinted(_ icon: CGImage, size: CGSize, color: NSColor) -> CGImage? {
        cached("t|\(ObjectIdentifier(icon).hashValue)|\(size.width)x\(size.height)|\(color.argb)|\(System.backingScale)") {
            generateImage(size, contextGenerator: { size, ctx in
                ctx.clear(CGRect(origin: .zero, size: size))
                ctx.clip(to: CGRect(origin: .zero, size: size), mask: icon)
                ctx.setFillColor(color.cgColor)
                ctx.fill(CGRect(origin: .zero, size: size))
            })
        }
    }

    static func cap(width: CGFloat, radius: CGFloat, trailing: Bool, bottom: Bool, color: NSColor) -> CGImage? {
        cached("c|\(width)|\(radius)|\(trailing)|\(bottom)|\(color.argb)|\(System.backingScale)") {
            generateImage(CGSize(width: width, height: radius), rotatedContext: { size, ctx in
                ctx.clear(CGRect(origin: .zero, size: size))
                let span = CGSize(width: radius * 2 + width + 1, height: radius * 2 + 1)
                let rect = CGRect(x: trailing ? width - span.width : 0, y: bottom ? radius - span.height : 0, width: span.width, height: span.height)
                ctx.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
                ctx.clip()
                ctx.setFillColor(color.cgColor)
                ctx.fill(CGRect(origin: .zero, size: size))
            })
        }
    }

    static func composedCut(_ data: (CGImage, NSEdgeInsets), size: CGSize, cuts: [ChatUnsupportedPapercutBand], incoming: Bool) -> CGImage? {
        let insets = data.1
        let key = "u|\(ObjectIdentifier(data.0).hashValue)|\(insets.top),\(insets.left),\(insets.bottom),\(insets.right)|\(size.width)x\(size.height)|\(cuts)|\(incoming)|\(System.backingScale)"
        return cached(key) {
            ChatMessageBubbleBackdrop.loomComposeCut(data, size: size, bands: cuts, tailInsets: ChatUnsupportedPapercutTailInsets(incoming: incoming))
        }
    }

    static func checkbox(checked: Bool, colors: InstantPageV2CheckboxColors, size: CGSize) -> CGImage? {
        cached("b|\(checked)|\(colors.background.argb)|\(colors.foreground.argb)|\(colors.border.argb)|\(size.width)x\(size.height)|\(System.backingScale)") {
            generateImage(size, rotatedContext: { size, ctx in
                ctx.clear(CGRect(origin: .zero, size: size))
                let rect = CGRect(origin: .zero, size: size)
                if checked {
                    drawPollSquareSelected(ctx, rect: rect, image: TelegramThemeHooks.shared.image(.iconPollSelected),
                                           backgroundColor: colors.background, foregroundColor: colors.foreground, flipVertical: true)
                } else {
                    drawPollSquareUnselected(ctx, rect: rect, borderColor: colors.border)
                }
            })
        }
    }
}

final class ChatLoomDrawnRichTextRefresh {
    private struct Handler {
        weak var owner: AnyObject?
        let handle: (HostedRowItem) -> Void
    }

    private static var handlers: [Handler] = []

    static func register(_ owner: AnyObject, _ handle: @escaping (HostedRowItem) -> Void) {
        handlers = handlers.filter { $0.owner != nil && $0.owner !== owner }
        handlers.append(Handler(owner: owner, handle: handle))
    }

    static func invalidate(_ item: HostedRowItem) {
        handlers = handlers.filter { $0.owner != nil }
        for handler in handlers { handler.handle(item) }
    }

    static func observe(_ highlight: InstantPageCodeHighlight, item: HostedRowItem) {
        highlight.refresh(owner: item) { [weak item] changed in
            guard changed else { return }
            DispatchQueue.main.async {
                if let item { invalidate(item) }
            }
        }
    }
}

final class ChatLoomDrawnRichTextCache {
    private final class Box {
        let image: CGImage
        let key: String
        init(_ image: CGImage, key: String) {
            self.image = image
            self.key = key
        }
    }

    private static let table = NSMapTable<AnyObject, Box>(keyOptions: .weakMemory, valueOptions: .strongMemory)
    private static let lock = NSLock()

    static func image(for owner: AnyObject, key: String, _ make: () -> CGImage?) -> CGImage? {
        lock.lock()
        let box = table.object(forKey: owner)
        lock.unlock()
        if let box, box.key == key { return box.image }
        guard let image = make() else { return nil }
        lock.lock()
        table.setObject(Box(image, key: key), forKey: owner)
        lock.unlock()
        return image
    }
}

struct ChatLoomDrawnRichTextContent {
    indirect enum Piece {
        case element(ChatLoomDrawnElement)
        case text(ChatLoomDrawnRichTextHost.Entry, CGPoint, String)
        case anchor(String, CGRect)
        case group(ChatLoomDrawnElement, [Piece])
    }

    struct BleedClip {
        let rect: CGRect
        let corners: ImageCorners
    }

    static let chevronSize = CGSize(width: 18, height: 18)
    static let quoteChevronSize: CGFloat = 22
    static let mediaBoxRadius: CGFloat = 8
    static let pressedAlpha: CGFloat = 0.8

    let theme: InstantPageTheme
    struct PhotoSource {
        let message: Message
        let account: Account
        let copyProtected: Bool
    }

    let item: HostedRowItem?
    let photo: PhotoSource?
    let hostsMedia: Bool
    let clip: BleedClip?
    let spoilersRevealed: Bool
    var pieces: [Piece] = []
    var buttons: [InstantPageInlineButtonAttachment] = []
    var codes: [String] = []
    var thinking: Set<String> = []
    var smoothing = true
    private var buttonBase = 0
    private var codeBase = 0
    private var scope: String
    private var local = 0

    init(theme: InstantPageTheme, item: HostedRowItem? = nil, photo: PhotoSource? = nil, hostsMedia: Bool = false,
         clip: BleedClip? = nil, scope: String = "rt", spoilersRevealed: Bool = false) {
        self.theme = theme
        self.item = item
        self.photo = photo
        self.hostsMedia = hostsMedia
        self.clip = clip
        self.scope = scope
        self.spoilersRevealed = spoilersRevealed
    }

    var hasText: Bool {
        func containsText(_ piece: Piece) -> Bool {
            switch piece {
            case .text: return true
            case let .group(_, children): return children.contains(where: containsText)
            default: return false
            }
        }
        return pieces.contains(where: containsText)
    }

    private mutating func nextId() -> String {
        local += 1
        return "\(scope)\(local)"
    }

    private mutating func appendText(lines: [CTLine], origins: [CGPoint], size: CGSize, lineHeight: CGFloat, string: NSAttributedString,
                                     fills: [(rect: CGRect, color: CGColor)] = [], links: [(range: NSRange, value: InstantPageUrlItem)] = [],
                                     emojis: [ChatLoomDrawnRichTextHost.Emoji] = [], spoilers: [ChatLoomDrawnRichTextHost.Spoiler] = [],
                                     excludedRects: [CGRect] = [], smooth: Bool = false, isListMarker: Bool = false,
                                     isSelectable: Bool = true, at point: CGPoint) {
        let scale = System.backingScale
        let aligned = CGPoint(x: floorToScreenPixels(scale, point.x), y: floorToScreenPixels(scale, point.y))
        let dx = point.x - aligned.x, dy = point.y - aligned.y
        var reveal: (() -> Void)?
        if !spoilers.isEmpty, let item = item as? ChatCompactTextItem {
            reveal = { [weak item] in item?.revealRichTextSpoilers() }
        }
        let entry = ChatLoomDrawnRichTextHost.Entry(lines: lines, origins: origins.map { CGPoint(x: $0.x + dx, y: $0.y + dy) },
                                                    size: CGSize(width: size.width + dx, height: size.height + dy), lineHeight: lineHeight, string: string,
                                                    fills: fills.map { (rect: $0.rect.offsetBy(dx: dx, dy: dy), color: $0.color) }, links: links,
                                                    emojis: emojis.map { ($0.range, $0.id, $0.rect.offsetBy(dx: dx, dy: dy)) },
                                                    spoilers: spoilers.map { ($0.range, $0.rect.offsetBy(dx: dx, dy: dy)) },
                                                    spoilerColor: spoilers.isEmpty ? nil : theme.textCategories.paragraph.color.cgColor,
                                                    onSpoilerReveal: reveal, smooth: smooth)
        entry.isListMarker = isListMarker
        entry.isSelectable = isSelectable && !isListMarker
        entry.excludedRects = excludedRects.map { $0.offsetBy(dx: dx, dy: dy) }
        pieces.append(.text(entry, aligned, nextId()))
    }

    private mutating func rect(_ frame: CGRect, color: NSColor, radius: CGFloat = 0, corners: ChatLoomDrawnElement.Corners? = nil) {
        var element = ChatLoomDrawnElement.rect(nextId(), frame, color: color, radius: radius)
        element.continuous = false
        element.corners = corners
        pieces.append(.element(element))
    }

    private mutating func image(_ image: CGImage, frame: CGRect) {
        let id = nextId()
        pieces.append(.element(ChatLoomDrawnGeneratedImages.element(id, image, frame)))
    }

    private mutating func chevron(center: CGPoint, color: NSColor, expanded: Bool) {
        var element = ChatLoomDrawnElement.rect(nextId(), CGRect(x: center.x - 5, y: center.y - 2.5, width: 10, height: 5), color: color)
        element.custom = "rtChevron"
        element.extra = ["s": .double(expanded ? -1 : 1)]
        pieces.append(.element(element))
    }

    private mutating func sub(origin: CGPoint) -> ChatLoomDrawnRichTextContent {
        let id = nextId()
        var content = ChatLoomDrawnRichTextContent(theme: theme, item: item, photo: photo, hostsMedia: false,
                                                  scope: "\(id).", spoilersRevealed: spoilersRevealed)
        content.buttonBase = buttonBase + buttons.count
        content.codeBase = codeBase + codes.count
        content.smoothing = smoothing
        return content
    }

    private static let measureContext: CGContext? = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0,
                                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)

    mutating func map(_ layout: InstantPageV2Layout, at origin: CGPoint) -> Bool {
        let saved = (scope, local)
        defer {
            scope = saved.0
            local = saved.1
        }
        for (index, item) in layout.items.enumerated() {
            scope = "\(saved.0)\(index)."
            local = 0
            guard map(item, at: origin) else { return false }
        }
        return true
    }

    private mutating func map(_ item: InstantPageV2LaidOutItem, at origin: CGPoint) -> Bool {
        switch item {
        case let .text(text):
            guard text.isThinking else {
                return self.text(text.textItem, at: CGPoint(x: origin.x + text.frame.minX, y: origin.y + text.frame.minY))
            }
            guard ChatLoomDrawnRichText.engineReveal else { return false }
            let before = pieces.count
            guard self.text(text.textItem, at: CGPoint(x: origin.x + text.frame.minX, y: origin.y + text.frame.minY)) else { return false }
            for case let .text(_, _, id) in pieces[before...] { thinking.insert(id) }
            return true
        case let .codeBlock(block):
            return codeBlock(block, at: origin)
        case let .divider(divider):
            rect(divider.frame.offsetBy(dx: origin.x, dy: origin.y), color: divider.color)
            return true
        case let .listMarker(marker):
            return listMarker(marker, at: origin)
        case let .blockQuoteBar(bar):
            rect(bar.frame.offsetBy(dx: origin.x, dy: origin.y), color: bar.color, radius: bar.cornerRadius)
            return true
        case let .blockQuoteDecoration(quote):
            return blockQuote(quote, at: origin)
        case let .shape(shape):
            let frame = shape.frame.offsetBy(dx: origin.x, dy: origin.y)
            switch shape.kind {
            case let .roundedRect(radius):
                rect(frame, color: shape.color, radius: radius)
            case .line:
                rect(frame, color: shape.color)
            }
            return true
        case let .pullQuoteMark(mark):
            let name = mark.kind == .open ? "Icon_RichText_QuoteOpen" : "Icon_RichText_QuoteClose"
            guard let icon = ChatLoomDrawnRichTextImages.named(name, color: mark.color) else { return true }
            image(icon, frame: mark.frame.offsetBy(dx: origin.x, dy: origin.y))
            return true
        case let .mediaPlaceholder(placeholder):
            let frame = placeholder.frame.offsetBy(dx: origin.x, dy: origin.y)
            if let first = placeholder.slideshowMedias.first {
                if hostsMediaNow {
                    slideshow(placeholder, first: first.index, frame: frame)
                }
                return true
            }
            rect(frame, color: theme.codeBlockBackgroundColor, radius: placeholder.cornerRadius)
            return true
        case let .details(details):
            return self.details(details, at: origin)
        case let .table(table):
            return self.table(table, at: origin)
        case .anchor:
            return true
        case let .buttonRow(row):
            for entry in row.buttons {
                guard button(entry.attachment, frame: entry.frame.offsetBy(dx: origin.x + row.frame.minX, dy: origin.y + row.frame.minY), isInline: false) else { return false }
            }
            return true
        case let .mediaImage(media):
            return self.media(media.media, frame: media.frame.offsetBy(dx: origin.x, dy: origin.y), cornerRadius: media.cornerRadius, spoiler: media.spoiler, isFile: false, drawsBox: true)
        case let .mediaMap(media):
            return self.media(media.media, frame: media.frame.offsetBy(dx: origin.x, dy: origin.y), cornerRadius: media.cornerRadius, spoiler: false, isFile: false, drawsBox: true)
        case let .mediaVideo(media):
            let audio = (media.media.media as? TelegramMediaFile).map { $0.isMusicFile || $0.isVoice } ?? false
            return self.media(media.media, frame: media.frame.offsetBy(dx: origin.x, dy: origin.y), cornerRadius: media.cornerRadius, spoiler: media.spoiler, isFile: media.isFile, drawsBox: !media.isFile && !audio)
        case let .formula(formula):
            return self.formula(formula, at: origin)
        case let .unsupported(unsupported):
            guard bandRow(unsupported, at: origin) else { return false }
            smoothing = System.backingScale == 1
            return true
        }
    }

    private mutating func text(_ item: InstantPageTextItem, at origin: CGPoint, isSelectable: Bool = true) -> Bool {
        guard !item.lines.isEmpty, item.frame.width.isFinite, item.frame.height.isFinite else { return false }
        var colored: [CTLine]?
        if let highlight = item.codeHighlight {
            if let lines = highlight.lines {
                guard lines.count == item.lines.count else { return false }
                colored = lines
            } else if let owner = self.item {
                ChatLoomDrawnRichTextRefresh.observe(highlight, item: owner)
            }
        }
        var lines: [CTLine] = []
        var origins: [CGPoint] = []
        var fills: [(rect: CGRect, color: CGColor)] = []
        var emojis: [ChatLoomDrawnRichTextHost.Emoji] = []
        var spoilers: [ChatLoomDrawnRichTextHost.Spoiler] = []
        var excludedRects: [CGRect] = []
        var inline: [(InstantPageInlineButtonAttachment, CGRect)] = []
        var formulas: [(CGImage, CGRect)] = []
        for (index, line) in item.lines.enumerated() {
            let lineFrame = item.alignedLineFrame(line)
            let concealed = spoilersRevealed ? [] : line.spoilerItems
            for spoiler in concealed {
                spoilers.append((spoiler.range, spoiler.frame.offsetBy(dx: lineFrame.minX, dy: 0)))
            }
            for emoji in line.emojiItems where !concealed.contains(where: { NSIntersectionRange($0.range, emoji.range).length > 0 }) {
                let color = emoji.emoji.color ?? emoji.textColor ?? theme.textCategories.paragraph.color
                if let id = ChatLoomDrawnInlineEmoji.register(InlineStickerItem(source: .attribute(emoji.emoji)), textColor: color) {
                    emojis.append((emoji.range, id, emoji.frame.offsetBy(dx: lineFrame.minX, dy: 0)))
                }
            }
            for marked in line.markedItems where marked.color.alphaComponent > 0 {
                let itemFrame = marked.frame.offsetBy(dx: lineFrame.minX, dy: 0)
                let height = floor(itemFrame.height * 1.2)
                let frame = CGRect(x: itemFrame.minX - 2, y: floor(itemFrame.minY + (itemFrame.height - height) / 2), width: itemFrame.width + 4, height: height)
                rect(frame.offsetBy(dx: origin.x, dy: origin.y), color: marked.color, radius: 3)
            }
            lines.append(colored?[index] ?? line.line)
            origins.append(CGPoint(x: lineFrame.minX, y: lineFrame.minY + lineFrame.height))
            for strike in line.strikethroughItems {
                let itemFrame = strike.frame.offsetBy(dx: lineFrame.minX, dy: 0)
                fills.append((CGRect(x: itemFrame.minX, y: itemFrame.minY + floor(lineFrame.height / 2 + 1), width: itemFrame.width, height: 1), strike.color.cgColor))
            }
            for button in line.buttonItems where !concealed.contains(where: { NSIntersectionRange($0.range, button.range).length > 0 }) {
                let localFrame = button.frame.offsetBy(dx: lineFrame.minX, dy: 0)
                excludedRects.append(localFrame)
                inline.append((button.attachment, localFrame.offsetBy(dx: origin.x, dy: origin.y)))
            }
            for formula in line.formulaItems where !concealed.contains(where: { NSIntersectionRange($0.range, formula.range).length > 0 }) {
                guard let image = Self.formulaImage(formula.attachment) else { continue }
                formulas.append((image, formula.frame.offsetBy(dx: lineFrame.minX + origin.x, dy: origin.y)))
            }
        }
        var links: [(range: NSRange, value: InstantPageUrlItem)] = []
        let string = item.attributedString
        string.enumerateAttribute(.URL, in: NSRange(location: 0, length: string.length), options: []) { value, range, _ in
            if let value = value as? InstantPageUrlItem, range.length > 0,
               !spoilers.contains(where: { NSIntersectionRange($0.range, range).length > 0 }) { links.append((range, value)) }
        }
        let size = CGSize(width: item.frame.width, height: max(item.frame.height, item.lines.last.map { $0.frame.maxY } ?? 0))
        appendText(lines: lines, origins: origins, size: size, lineHeight: item.lines[0].frame.height, string: string,
                   fills: fills, links: links, emojis: emojis, spoilers: spoilers, excludedRects: excludedRects,
                   isSelectable: isSelectable, at: origin)
        smoothing = System.backingScale == 1
        for (attachment, frame) in inline {
            guard button(attachment, frame: frame, isInline: true) else { return false }
        }
        for (image, frame) in formulas {
            self.image(image, frame: frame)
        }
        return true
    }

    static func formulaImage(_ attachment: InstantPageMathAttachment) -> CGImage? {
        let image = attachment.rendered.image
        return ChatLoomDrawnRichTextCache.image(for: attachment, key: "\(image.size.width)x\(image.size.height)") {
            image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        }
    }

    private mutating func formula(_ formula: InstantPageV2FormulaItem, at origin: CGPoint) -> Bool {
        guard let image = Self.formulaImage(formula.attachment) else { return true }
        let frame = formula.frame.offsetBy(dx: origin.x, dy: origin.y)
        guard formula.isScrollable else {
            self.image(image, frame: formula.imageFrame.offsetBy(dx: frame.minX, dy: frame.minY))
            return true
        }
        var content = sub(origin: frame.origin)
        content.image(image, frame: formula.imageFrame)
        var scroll = ChatLoomDrawnElement.rect(nextId(), frame, color: .clear)
        scroll.custom = "rtScroll"
        scroll.continuous = false
        scroll.extra = ["cw": .double(Double(max(formula.scrollContentSize.width, formula.imageFrame.maxX)))]
        pieces.append(.group(scroll, content.pieces))
        return true
    }

    private mutating func clippedBar(_ bar: CGRect, container: CGRect, radius: CGFloat, color: NSColor) -> Bool {
        guard radius > 0 else {
            rect(bar, color: color)
            return true
        }
        let trailing = abs(bar.maxX - container.maxX) < 0.01 && abs(bar.minX - container.minX) >= 0.01
        guard abs(bar.minY - container.minY) < 0.01, abs(bar.maxY - container.maxY) < 0.01, bar.height >= radius * 2,
              trailing || abs(bar.minX - container.minX) < 0.01,
              let top = ChatLoomDrawnRichTextImages.cap(width: bar.width, radius: radius, trailing: trailing, bottom: false, color: color),
              let bottom = ChatLoomDrawnRichTextImages.cap(width: bar.width, radius: radius, trailing: trailing, bottom: true, color: color) else { return false }
        image(top, frame: CGRect(x: bar.minX, y: bar.minY, width: bar.width, height: radius))
        if bar.height > radius * 2 {
            rect(CGRect(x: bar.minX, y: bar.minY + radius, width: bar.width, height: bar.height - radius * 2), color: color)
        }
        image(bottom, frame: CGRect(x: bar.minX, y: bar.maxY - radius, width: bar.width, height: radius))
        return true
    }

    private mutating func codeBlock(_ block: InstantPageV2CodeBlockItem, at origin: CGPoint) -> Bool {
        let frame = block.frame.offsetBy(dx: origin.x, dy: origin.y)
        let radius = block.cornerRadius
        rect(frame, color: block.backgroundColor, radius: radius)
        guard clippedBar(CGRect(x: frame.minX, y: frame.minY, width: 3, height: frame.height), container: frame, radius: radius, color: block.headerColor) else { return false }
        if let header = block.headerText, block.headerHeight > 0 {
            guard block.headerHeight >= radius else { return false }
            let headerRect = CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: block.headerHeight)
            rect(headerRect, color: block.headerColor.withAlphaComponent(0.2), corners: .init(radius, radius, 0, 0))
            let attributed = NSAttributedString(string: header, attributes: [.font: NSFont.medium(.text), .foregroundColor: block.headerColor])
            let line = CTLineCreateWithAttributedString(attributed)
            let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
            let baseline = CGPoint(x: 8, y: headerRect.height / 2 + bounds.height / 2 - 1)
            appendText(lines: [line], origins: [baseline], size: headerRect.size, lineHeight: headerRect.height, string: attributed, smooth: smoothing, isSelectable: false, at: headerRect.origin)
            if let icon = ChatLoomDrawnRichTextImages.named("Icon_CopyCode", color: block.headerColor) {
                let size = icon.backingSize
                image(icon, frame: CGRect(x: headerRect.maxX - size.width - 6, y: headerRect.minY + (headerRect.height - size.height) / 2,
                                          width: size.width, height: size.height))
            }
            pieces.append(.anchor("richtext:code:\(codeBase + codes.count)", headerRect))
            codes.append(block.textItem.attributedString.string)
        }
        return text(block.textItem, at: CGPoint(x: frame.minX + block.textItem.frame.minX, y: frame.minY + block.textItem.frame.minY))
    }

    private mutating func listMarker(_ marker: InstantPageV2ListMarkerItem, at origin: CGPoint) -> Bool {
        let frame = marker.frame.offsetBy(dx: origin.x, dy: origin.y)
        switch marker.kind {
        case .bullet:
            var element = ChatLoomDrawnElement.circle(nextId(), CGRect(origin: frame.origin.toScreenPixel, size: frame.size), color: marker.color)
            element.continuous = false
            pieces.append(.element(element))
        case let .number(text):
            let font = NSFont.normal(theme.textCategories.paragraph.font.size)
            let attributed = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: marker.color])
            let line = CTLineCreateWithAttributedString(attributed)
            let baseline = CGPoint(x: 0, y: frame.height / 2 + (font.ascender + font.descender) / 2)
            appendText(lines: [line], origins: [baseline], size: frame.size, lineHeight: frame.height, string: attributed, smooth: smoothing, isListMarker: true, at: frame.origin)
        case let .checklist(checked, colors):
            guard let box = ChatLoomDrawnRichTextImages.checkbox(checked: checked, colors: colors, size: frame.size) else { return false }
            image(box, frame: frame)
        }
        return true
    }

    private mutating func blockQuote(_ quote: InstantPageV2BlockQuoteDecorationItem, at origin: CGPoint) -> Bool {
        let frame = quote.frame.offsetBy(dx: origin.x, dy: origin.y)
        rect(frame, color: quote.color.withAlphaComponent(0.1), radius: quote.backgroundCornerRadius)
        let bar = CGRect(x: quote.rtl ? frame.maxX - quote.barWidth : frame.minX, y: frame.minY, width: quote.barWidth, height: frame.height)
        guard clippedBar(bar, container: frame, radius: quote.backgroundCornerRadius, color: quote.color) else { return false }
        if let disclosure = quote.disclosure {
            let size = Self.quoteChevronSize
            let header = CGRect(x: quote.rtl ? frame.minX + 2 : frame.maxX - size - 2, y: frame.minY + 1, width: size, height: size)
            chevron(center: CGPoint(x: header.minX + size / 2, y: header.minY + size / 2), color: quote.color, expanded: disclosure.isExpanded)
            pieces.append(.anchor("richtext:quote:\(disclosure.index)", header))
        } else if quote.drawsIcon, let icon = ChatLoomDrawnRichTextImages.named("Icon_Quote", color: quote.color) {
            let size = icon.backingSize
            image(icon, frame: CGRect(x: quote.rtl ? frame.minX + 4 : frame.maxX - 4 - size.width, y: frame.minY + 4, width: size.width, height: size.height))
        }
        return true
    }

    private mutating func details(_ details: InstantPageV2DetailsItem, at origin: CGPoint) -> Bool {
        let base = CGPoint(x: origin.x + details.frame.minX, y: origin.y + details.frame.minY)
        guard text(details.titleTextItem, at: CGPoint(x: base.x + details.titleTextItem.frame.minX, y: base.y + details.titleTextItem.frame.minY), isSelectable: false) else { return false }
        let header = details.titleFrame.offsetBy(dx: base.x, dy: base.y)
        let inset = details.sideInset + Self.chevronSize.width * 0.5
        let center = CGPoint(x: details.rtl ? details.titleFrame.width - inset : inset,
                             y: floorToScreenPixels(System.backingScale, details.titleFrame.midY))
        chevron(center: CGPoint(x: header.minX + center.x, y: header.minY + center.y), color: theme.textCategories.paragraph.color, expanded: details.isExpanded)
        pieces.append(.anchor("richtext:details:\(details.index)", header))
        if details.isExpanded, let inner = details.innerLayout {
            let saved = hostsMediaOverride
            hostsMediaOverride = true
            defer { hostsMediaOverride = saved }
            return map(inner, at: CGPoint(x: base.x, y: base.y + details.titleFrame.maxY))
        }
        return true
    }

    private var hostsMediaOverride: Bool?

    private var hostsMediaNow: Bool {
        hostsMediaOverride ?? hostsMedia
    }

    static func scrollerThumbId(_ scrollId: String) -> String {
        scrollId + ".thumb"
    }

    static func viewportCorners(_ cell: CGRect, outer: CGRect, radius: CGFloat) -> ChatLoomDrawnElement.Corners {
        func touches(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) < 0.51 }
        let left = touches(cell.minX, outer.minX)
        let right = touches(cell.maxX, outer.maxX) || cell.maxX > outer.maxX
        let top = touches(cell.minY, outer.minY)
        let bottom = touches(cell.maxY, outer.maxY)
        return .init(top && left ? radius : 0, top && right ? radius : 0, bottom && left ? radius : 0, bottom && right ? radius : 0)
    }

    private mutating func table(_ table: InstantPageV2TableItem, at origin: CGPoint) -> Bool {
        let base = CGPoint(x: origin.x + table.frame.minX, y: origin.y + table.frame.minY)
        if let titleFrame = table.titleFrame, let title = table.titleSubLayout {
            var content = sub(origin: .zero)
            guard content.map(title, at: CGPoint(x: base.x + titleFrame.minX, y: base.y + titleFrame.minY)) else { return false }
            pieces += content.pieces
            buttons += content.buttons
            codes += content.codes
            smoothing = content.smoothing
        }
        let grid = CGPoint(x: base.x, y: base.y + (table.titleFrame?.height ?? 0))
        let radius = table.outerCornerRadius
        guard table.isHorizontallyScrollable else {
            let outer = table.outerFrame.offsetBy(dx: grid.x, dy: grid.y)
            let clamped = min(radius, outer.width / 2, outer.height / 2)
            for cell in table.cells {
                guard let background = cell.backgroundColor else { continue }
                let frame = cell.frame.offsetBy(dx: grid.x, dy: grid.y)
                guard let corners = ChatLoomDrawnRichTextContent.corners(of: frame, in: outer, radius: clamped) else { return false }
                rect(frame, color: background, corners: corners)
            }
            for line in table.horizontalLines + table.verticalLines {
                let frame = line.offsetBy(dx: grid.x, dy: grid.y)
                guard let corners = ChatLoomDrawnRichTextContent.corners(of: frame, in: outer, radius: clamped),
                      corners == ChatLoomDrawnElement.Corners(0, 0, 0, 0) else { return false }
                rect(frame, color: table.borderColor)
            }
            if table.bordered {
                var element = ChatLoomDrawnElement.rect(nextId(), outer.insetBy(dx: -0.5, dy: -0.5), color: .clear, radius: clamped > 0 ? clamped + 0.5 : 0)
                element.continuous = false
                element.borderColor = table.borderColor
                element.borderWidth = 1
                pieces.append(.element(element))
            }
            for cell in table.cells {
                guard let sub = cell.subLayout else { continue }
                var content = self.sub(origin: .zero)
                guard content.map(sub, at: CGPoint(x: grid.x + cell.frame.minX, y: grid.y + cell.frame.minY)) else { return false }
                pieces += content.pieces
                buttons += content.buttons
                codes += content.codes
                smoothing = content.smoothing
            }
            return true
        }
        let lineWidth: CGFloat = 1
        let viewport = CGRect(x: grid.x + lineWidth / 2, y: grid.y + table.outerFrame.minY, width: table.frame.width - lineWidth, height: table.outerFrame.height)
        let local = CGPoint(x: -viewport.minX, y: -viewport.minY)
        var content = sub(origin: viewport.origin)
        let localOuter = CGRect(x: 0, y: 0, width: viewport.width, height: viewport.height)
        for cell in table.cells {
            guard let background = cell.backgroundColor else { continue }
            let frame = cell.frame.offsetBy(dx: grid.x + local.x, dy: grid.y + local.y)
            content.rect(frame, color: background, corners: Self.viewportCorners(frame, outer: localOuter, radius: radius))
        }
        for line in table.horizontalLines + table.verticalLines {
            content.rect(line.offsetBy(dx: grid.x + local.x, dy: grid.y + local.y), color: table.borderColor)
        }
        for cell in table.cells {
            guard let sub = cell.subLayout else { continue }
            var cellContent = content.sub(origin: .zero)
            guard cellContent.map(sub, at: CGPoint(x: grid.x + local.x + cell.frame.minX, y: grid.y + local.y + cell.frame.minY)) else { return false }
            content.pieces += cellContent.pieces
            content.buttons += cellContent.buttons
            content.codes += cellContent.codes
            content.smoothing = cellContent.smoothing
        }
        var scroll = ChatLoomDrawnElement.rect(nextId(), viewport, color: .clear, radius: radius)
        scroll.custom = "rtScroll"
        scroll.continuous = false
        scroll.extra = ["cw": .double(Double(table.contentSize.width - lineWidth))]
        pieces.append(.group(scroll, content.pieces))
        buttons += content.buttons
        codes += content.codes
        smoothing = content.smoothing
        if table.bordered {
            var border = ChatLoomDrawnElement.rect(nextId(), viewport.insetBy(dx: -0.5, dy: -0.5), color: .clear, radius: radius > 0 ? radius + 0.5 : 0)
            border.continuous = false
            border.borderColor = table.borderColor
            border.borderWidth = lineWidth
            pieces.append(.element(border))
        }
        let trackInset: CGFloat = 4
        let track = CGRect(x: base.x + trackInset, y: base.y + table.frame.height - v2TableScrollerHeight + trackInset,
                           width: table.frame.width - trackInset * 2, height: v2TableScrollerHeight - trackInset * 2)
        let visibleRatio = max(0.12, min(1.0, table.frame.width / table.contentSize.width))
        let thumb = CGRect(x: track.minX, y: track.minY, width: min(track.width, max(28, track.width * visibleRatio)), height: track.height)
        rect(track, color: table.borderColor.withAlphaComponent(0.25), radius: track.height / 2)
        var knob = ChatLoomDrawnElement.rect(Self.scrollerThumbId(scroll.id), thumb, color: theme.textCategories.paragraph.color.withAlphaComponent(0.55), radius: thumb.height / 2)
        knob.continuous = false
        knob.custom = "rtThumb"
        knob.extra = ["sp": .double(Double(track.width - thumb.width))]
        pieces.append(.element(knob))
        pieces.append(.anchor("richtext:tableScroller", track))
        return true
    }

    static func corners(of rect: CGRect, in outer: CGRect, radius: CGFloat) -> ChatLoomDrawnElement.Corners? {
        guard outer.insetBy(dx: -0.01, dy: -0.01).contains(rect) else { return nil }
        var result = ChatLoomDrawnElement.Corners(0, 0, 0, 0)
        guard radius > 0 else { return result }
        let squares: [(CGRect, CGPoint, CGPoint, WritableKeyPath<ChatLoomDrawnElement.Corners, CGFloat>)] = [
            (CGRect(x: outer.minX, y: outer.minY, width: radius, height: radius), CGPoint(x: outer.minX, y: outer.minY), CGPoint(x: rect.minX, y: rect.minY), \.topLeading),
            (CGRect(x: outer.maxX - radius, y: outer.minY, width: radius, height: radius), CGPoint(x: outer.maxX, y: outer.minY), CGPoint(x: rect.maxX, y: rect.minY), \.topTrailing),
            (CGRect(x: outer.minX, y: outer.maxY - radius, width: radius, height: radius), CGPoint(x: outer.minX, y: outer.maxY), CGPoint(x: rect.minX, y: rect.maxY), \.bottomLeading),
            (CGRect(x: outer.maxX - radius, y: outer.maxY - radius, width: radius, height: radius), CGPoint(x: outer.maxX, y: outer.maxY), CGPoint(x: rect.maxX, y: rect.maxY), \.bottomTrailing)
        ]
        for (square, corner, own, path) in squares {
            let overlap = square.intersection(rect)
            guard !overlap.isNull, overlap.width > 0.01, overlap.height > 0.01 else { continue }
            guard abs(corner.x - own.x) < 0.01, abs(corner.y - own.y) < 0.01, rect.width >= radius, rect.height >= radius else { return nil }
            result[keyPath: path] = radius
        }
        return result
    }

    private mutating func button(_ attachment: InstantPageInlineButtonAttachment, frame: CGRect, isInline: Bool) -> Bool {
        guard frame.width > 0, frame.height > 0 else { return false }
        let isDisabled = !attachment.isEnabled
        let pressed = attachment.isPressed && !isDisabled
        let colors = instantPageButtonColors(attachment, theme: theme, isInline: isInline, isDisabled: isDisabled)
        var target: ChatLoomDrawnRichTextContent
        if pressed {
            target = sub(origin: frame.origin)
        } else {
            target = self
        }
        let offset = pressed ? CGPoint(x: -frame.minX, y: -frame.minY) : .zero
        let local = frame.offsetBy(dx: offset.x, dy: offset.y)
        if let fill = colors.fill, !attachment.isEmojiOnly {
            target.rect(local, color: fill, radius: local.height / 2)
        }
        let label = attachment.labelString.mutableCopy() as! NSMutableAttributedString
        if label.length != 0 {
            let full = NSRange(location: 0, length: label.length)
            label.addAttribute(.foregroundColor, value: colors.label, range: full)
            var emojiRanges: [NSRange] = []
            label.enumerateAttribute(TextInputAttributes.embedded, in: full, options: [.longestEffectiveRangeNotRequired]) { value, range, _ in
                guard let item = value as? InlineStickerItem else { return }
                label.addAttribute(.foregroundColor, value: NSColor.clear, range: range)
                if case .attribute = item.source { emojiRanges.append(range) }
            }
            let labelOrigin = instantPageButtonLabelOrigin(attachment: attachment, frame: frame)
            var emojis: [ChatLoomDrawnRichTextHost.Emoji] = []
            for (range, item) in zip(emojiRanges, attachment.labelEmojiItems) {
                let color = item.emoji.color ?? colors.label
                if let id = ChatLoomDrawnInlineEmoji.register(InlineStickerItem(source: .attribute(item.emoji)), textColor: color) {
                    emojis.append((range, id, item.frame.offsetBy(dx: labelOrigin.x - frame.minX, dy: labelOrigin.y - frame.minY)))
                }
            }
            let typographicY = labelOrigin.y + attachment.ascent - attachment.verticalPadding
            let line = CTLineCreateWithAttributedString(label)
            var y = typographicY
            if let context = Self.measureContext {
                context.textMatrix = CGAffineTransform(scaleX: 1.0, y: -1.0)
                context.textPosition = .zero
                let ink = CTLineGetImageBounds(line, context)
                if !ink.isNull, !ink.isInfinite, ink.height > 0 {
                    y = frame.midY + ink.midY
                }
            }
            var fills: [(rect: CGRect, color: CGColor)] = []
            let strikeY = floor(frame.midY)
            label.enumerateAttribute(.instantPageStrikethroughAttribute, in: full, options: []) { value, range, _ in
                guard value != nil else { return }
                let lower = CTLineGetOffsetForStringIndex(line, range.location, nil)
                let upper = CTLineGetOffsetForStringIndex(line, range.location + range.length, nil)
                let width = abs(upper - lower)
                guard width > 0 else { return }
                fills.append((CGRect(x: labelOrigin.x + min(lower, upper) - frame.minX, y: strikeY - frame.minY, width: width, height: 1), colors.label.cgColor))
            }
            target.appendText(lines: [line], origins: [CGPoint(x: labelOrigin.x - frame.minX, y: y - frame.minY)], size: frame.size,
                              lineHeight: frame.height, string: label, fills: fills, emojis: emojis, smooth: !isInline && smoothing, isSelectable: false, at: local.origin)
        }
        if attachment.presentation.drawsChrome, !isInline, !isDisabled, let icon = instantPageButtonActionIcon(attachment.icon) {
            let size = CGSize(width: CGFloat(icon.width) / System.backingScale, height: CGFloat(icon.height) / System.backingScale)
            let insets = instantPageButtonIconInsets(pillHeight: frame.height)
            if let tinted = ChatLoomDrawnRichTextImages.tinted(icon, size: size, color: colors.label) {
                target.image(tinted, frame: CGRect(x: local.maxX - size.width - insets.horizontal, y: local.minY + insets.vertical, width: size.width, height: size.height))
            }
        }
        if pressed {
            var group = ChatLoomDrawnElement.rect(nextId(), frame, color: .clear)
            group.custom = "rtGroup"
            group.alpha = Self.pressedAlpha
            pieces.append(.group(group, target.pieces))
        } else {
            self = target
        }
        pieces.append(.anchor("richtext:button:\(buttonBase + buttons.count)", frame))
        buttons.append(attachment)
        return true
    }

    private mutating func bandRow(_ unsupported: InstantPageV2UnsupportedItem, at origin: CGPoint) -> Bool {
        let frame = unsupported.frame.offsetBy(dx: origin.x, dy: origin.y)
        guard frame.width > 0, frame.height > 0 else { return true }
        let scale = System.backingScale
        let snapped = CGPoint(x: (frame.minX * scale).rounded(.down) / scale, y: (frame.minY * scale).rounded(.down) / scale)
        let offset = CGPoint(x: frame.minX - snapped.x, y: frame.minY - snapped.y)
        let size = CGSize(width: ((frame.width + offset.x) * scale).rounded(.up) / scale, height: ((frame.height + offset.y) * scale).rounded(.up) / scale)
        let layout = unsupported.layout
        let drawRect = CGRect(origin: offset, size: frame.size)
        guard let bitmap = ChatLoomDrawnRichTextCache.image(for: layout as AnyObject, key: "\(drawRect)|\(size.width)x\(size.height)|\(scale)", {
            generateImage(size, scale: scale, rotatedContext: { size, ctx in
                ctx.clear(CGRect(origin: .zero, size: size))
                layout.draw(in: ctx, rect: drawRect)
            })
        }) else { return false }
        self.image(bitmap, frame: CGRect(origin: snapped, size: size))
        let pill = layout.pillRect(in: unsupported.frame).offsetBy(dx: origin.x, dy: origin.y)
        if pill.width > 0, pill.height > 0 {
            pieces.append(.anchor("richtext:unsupported", pill))
        }
        return true
    }

    private func bleedCorners(_ frame: CGRect) -> (corners: ImageCorners, flags: String)? {
        guard let clip, frame.minX < clip.rect.minX + 0.5 || frame.maxX > clip.rect.maxX - 0.5 else { return nil }
        func touches(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) < 1 }
        let top = touches(frame.minY, clip.rect.minY)
        let bottom = touches(frame.maxY, clip.rect.maxY)
        let left = touches(frame.minX, clip.rect.minX)
        let right = touches(frame.maxX, clip.rect.maxX)
        let flags = (top ? "t" : "") + (bottom ? "b" : "") + (left ? "l" : "") + (right ? "r" : "")
        return (ImageCorners(topLeft: top && left ? clip.corners.topLeft : .Corner(0), topRight: top && right ? clip.corners.topRight : .Corner(0),
                             bottomLeft: bottom && left ? clip.corners.bottomLeft : .Corner(0), bottomRight: bottom && right ? clip.corners.bottomRight : .Corner(0)), flags)
    }

    private mutating func slideshow(_ placeholder: InstantPageV2MediaPlaceholderItem, first: Int, frame: CGRect) {
        let id = nextId()
        let slides = placeholder.slideshowMedias
        let page = ChatLoomDrawnRichTextSlides.page(item, first: first, slides: slides)
        let square = placeholder.cornerRadius <= 0
        let protected = photo.map { $0.copyProtected || $0.message.containsSecretMedia } ?? false
        let values: [Value] = slides.map { media in
            var fields: [String: Value] = ["id": .int(media.index)]
            if let source = photoImage(media, frame: frame, square: square, bleed: nil, spoiler: false) {
                fields["image"] = .string(source)
            } else {
                fields["native"] = .string("m.\(media.index).0.0.\(square ? 1 : 0).")
            }
            return .record(LoomRecord(fields))
        }
        var element = ChatLoomDrawnElement.rect(id, frame, color: theme.codeBlockBackgroundColor, radius: placeholder.cornerRadius)
        element.custom = "rtSlide"
        element.extra = ["first": .int(first), "position": .int(page), "pages": .list(values), "pc": .bool(protected)]
        let active = slides[page]
        if let image = active.media as? TelegramMediaImage, image.videoRepresentations.isEmpty {
            element.extra["rtPhoto"] = .int(active.index)
        }
        pieces.append(.element(element))
        pieces.append(.anchor("richtext:media:\(active.index)", frame))
    }

    private mutating func media(_ media: InstantPageMedia, frame: CGRect, cornerRadius: CGFloat, spoiler: Bool, isFile: Bool, drawsBox: Bool) -> Bool {
        if drawsBox {
            rect(frame, color: theme.codeBlockBackgroundColor, radius: Self.mediaBoxRadius)
        }
        guard hostsMediaNow else { return true }
        let bleed = bleedCorners(frame)
        let square = cornerRadius <= 0
        let id = nextId()
        let hidden = spoiler && !ChatLoomDrawnRichTextSlides.isRevealed(media.index, in: item)
        if !isFile, let name = photoImage(media, frame: frame, square: square, bleed: bleed?.corners, spoiler: hidden) {
            var element = ChatLoomDrawnElement.source(id, name, frame, mode: "stretch")
            element.extra["pc"] = .bool(photo?.copyProtected == true)
            if media.media is TelegramMediaImage, !hidden {
                element.extra["rtPhoto"] = .int(media.index)
            }
            pieces.append(.element(element))
            if hidden {
                let corners = bleed?.corners ?? ImageCorners(radius: square ? 0 : .cornerRadius)
                pieces.append(.element(ChatLoomDrawnWebpageMedia.spoilerElement(id + ".spoiler", frame: frame, corners: corners, pill: nil, icon: nil)))
            }
        } else if let file = media.media as? TelegramMediaFile, item is any ChatLoomRichDocumentHost,
                  isFile || file.isMusic || file.isVoice {
            var element = ChatLoomDrawnElement.rect(id, frame, color: .clear)
            element.extra[isFile ? "rtFile" : "rtAudio"] = .int(media.index)
            pieces.append(.element(element))
        } else if !isFile, media.media is TelegramMediaMap, let host = item as? any ChatLoomRichDocumentHost,
                  let name = mapImage(media, frame: frame, bleed: bleed?.corners) {
            pieces.append(.element(.source(id, name, frame, mode: "stretch")))
            let pin = host.presentation.icons.chatMapPin
            let size = pin.backingSize
            let pinFrame = CGRect(x: frame.minX + round((frame.width - size.width) / 2), y: frame.minY + round((frame.height - size.height) / 2),
                                  width: size.width, height: size.height)
            pieces.append(.element(ChatLoomDrawnGeneratedImages.element(id + ".pin", pin, pinFrame)))
        } else if !isFile, !hidden, let file = media.media as? TelegramMediaFile, file.isVideo || file.isAnimated, !file.isInstantVideo,
                  let still = videoStill(media, file: file, frame: frame, square: square, bleed: bleed?.corners) {
            var element = ChatLoomDrawnElement.source(id, still, frame, mode: "stretch")
            element.extra["pc"] = .bool(photo?.copyProtected == true)
            pieces.append(.element(element))
            pieces.append(.element(.media(id + ".player", kind: "rt", argument: "video.\(media.index).\(square ? 1 : 0)", frame)))
            if !file.isAnimated, let badge = durationBadge(file, frame: frame) {
                pieces.append(.element(.source(id + ".duration", badge.name, badge.frame, mode: "stretch")))
            }
        } else {
            let argument = "m.\(media.index).\(isFile ? 1 : 0).\(spoiler ? 1 : 0).\(square ? 1 : 0).\(bleed?.flags ?? "")"
            pieces.append(.element(.media(id, kind: "rt", argument: argument, frame)))
        }
        let action = hidden && media.media is TelegramMediaImage ? "reveal" : isFile ? "file" : "media"
        if !isFile || !(item is any ChatLoomRichDocumentHost) {
            pieces.append(.anchor("richtext:\(action):\(media.index)", frame))
        }
        return true
    }

    private func mapImage(_ media: InstantPageMedia, frame: CGRect, bleed: ImageCorners?) -> String? {
        guard let host = item as? any ChatLoomRichDocumentHost, let message = host.message,
              let (_, parameters) = ChatLoomDrawnRichText.mediaConfig(host)(media.media, frame.size, media.index, false),
              let map = parameters as? ChatMediaMapLayoutParameters, let resource = map.resource as? MapSnapshotMediaResource else { return nil }
        var arguments = map.arguments
        if let bleed {
            arguments = TransformImageArguments(corners: bleed, imageSize: arguments.imageSize, boundingSize: arguments.boundingSize, intrinsicInsets: arguments.intrinsicInsets)
        }
        let account = host.context.account
        let token = "\(ChatLoomDrawnWebpage.messageToken(message))_rtmap\(media.index)_\(resource.latitude)_\(resource.longitude)_\(resource.width)x\(resource.height)_\(ChatLoomDrawnWebpage.argumentsToken(arguments))"
        return ChatLoomDrawnWebpage.store(ChatLoomDrawnWebpage.imagePrefix + token, .transform(signal: { _ in
            chatMapSnapshotImage(account: account, resource: resource)
        }, arguments: arguments))
    }

    private func videoStill(_ media: InstantPageMedia, file: TelegramMediaFile, frame: CGRect, square: Bool, bleed: ImageCorners?) -> String? {
        guard let photo, !photo.message.containsSecretMedia else { return nil }
        let size = frame.size
        let dimensions = file.dimensions?.size ?? size
        let corners = bleed ?? ImageCorners(radius: square ? 0 : .cornerRadius)
        let arguments = TransformImageArguments(corners: corners, imageSize: dimensions.aspectFitted(size), boundingSize: size,
                                                intrinsicInsets: NSEdgeInsets(), resizeMode: .blurBackground)
        let parent = photo.message.withUpdatedMedia([file])
        let account = photo.account
        let token = "\(ChatLoomDrawnWebpage.messageToken(photo.message))_rtv\(media.index)_\(file.fileId.id)_\(ChatLoomDrawnWebpage.argumentsToken(arguments))"
        return ChatLoomDrawnWebpage.store(ChatLoomDrawnWebpage.imagePrefix + token, .transform(signal: { scale in
            chatMessageVideo(account: account, fileReference: FileMediaReference.message(message: MessageReference(parent), media: file), scale: scale)
        }, arguments: arguments))
    }

    private func durationBadge(_ file: TelegramMediaFile, frame: CGRect) -> (name: String, frame: CGRect)? {
        guard let duration = file.duration, duration > 0, let photo else { return nil }
        let text = String.durationTransformed(elapsed: Int(duration))
        let layout = TextNode.layoutText(.initialize(string: text, color: .white, font: .normal(.text)), nil, 1, .end, NSMakeSize(frame.width, .greatestFiniteMagnitude), nil, false, .center)
        let size = NSMakeSize(layout.0.size.width + 10, layout.0.size.height + 6)
        guard size.width + 12 <= frame.width, size.height + 12 <= frame.height else { return nil }
        let name = ChatLoomDrawnWebpage.store("\(ChatLoomDrawnWebpage.imagePrefix)dur:\(ChatLoomDrawnWebpage.messageToken(photo.message)):\(size.width)x\(size.height):\(text)", .duration(layout.0, layout.1))
        return (name, CGRect(x: frame.minX + 6, y: frame.minY + 6, width: size.width, height: size.height))
    }

    private func photoImage(_ media: InstantPageMedia, frame: CGRect, square: Bool, bleed: ImageCorners?, spoiler: Bool) -> String? {
        guard let photo else { return nil }
        if !spoiler, let file = media.media as? TelegramMediaFile, file.isChatStaticSticker,
           !file.isAnimatedSticker, !file.isVideoSticker, !file.isWebm {
            return ChatLoomDrawnWebpage.staticSticker(file, id: "", frame: frame, account: photo.account, small: false).name
        }
        guard let image = media.media as? TelegramMediaImage, image.videoRepresentations.isEmpty else { return nil }
        let size = frame.size
        let dimensions = image.representationForDisplayAtSize(PixelDimensions(size))?.dimensions.size ?? size
        let corners = bleed ?? ImageCorners(radius: square ? 0 : .cornerRadius)
        let arguments = TransformImageArguments(corners: corners, imageSize: dimensions.aspectFitted(size), boundingSize: size,
                                                intrinsicInsets: NSEdgeInsets(), resizeMode: .blurBackground)
        let message = photo.message
        let parent = message.withUpdatedMedia([image])
        let account = photo.account
        let hidden = spoiler || message.containsSecretMedia
        let automatic = (item as? any ChatLoomRichDocumentHost)?.richDocumentDownload.isDownloable(parent) == true
            && (!LockdownContentPolicy.restrictsAutomaticMedia || LockdownContentPolicy.trusts(parent))
        let token = "\(ChatLoomDrawnWebpage.messageToken(message))_rt\(media.index)_\(image.imageId.id)_\(hidden)_\(automatic)_\(ChatLoomDrawnWebpage.argumentsToken(arguments))"
        return ChatLoomDrawnWebpage.store(ChatLoomDrawnWebpage.imagePrefix + token, .transform(signal: { scale in
            let reference = ImageMediaReference.message(message: MessageReference(parent), media: image)
            return hidden ? chatSecretPhoto(account: account, imageReference: reference, scale: scale)
                : chatMessagePhoto(account: account, imageReference: reference, scale: scale, autoFetchFullSize: automatic)
        }, arguments: arguments))
    }
}

enum ChatLoomDrawnRichText {
    static let showMoreTopInset: CGFloat = 2
    static let engineReveal = true

    static func place(_ piece: ChatLoomDrawnRichTextContent.Piece, body: inout ChatLoomTextBubble.Text?, chrome: inout ChatLoomDrawnChrome) -> Bool {
        switch piece {
        case let .element(element):
            if let index = element.extra["rtFile"]?.asInt, let host = chrome.rowItem as? any ChatLoomRichDocumentHost {
                return addFile(index, element: element, host: host, to: &chrome)
            }
            if let index = element.extra["rtAudio"]?.asInt, let host = chrome.rowItem as? any ChatLoomRichDocumentHost {
                return addAudio(index, element: element, host: host, to: &chrome)
            }
            guard chrome.element(element) else { return false }
            if let index = element.extra["rtPhoto"]?.asInt, let host = chrome.rowItem as? any ChatLoomRichDocumentHost,
               let message = host.message, let photo = host.richDocumentLayout.allMedias().first(where: { $0.index == index })?.media as? TelegramMediaImage {
                let rect = element.frame.focus(CGSize(width: 40, height: 40)).offsetBy(dx: element.frame.minX, dy: element.frame.minY)
                return ChatLoomDrawnRichMediaStatus.addPhoto(photo, message: message.withUpdatedMedia([photo]), slot: "rt\(index)", frame: rect, id: element.id + ".status", to: &chrome)
            }
            return true
        case let .text(entry, point, id):
            guard let placeholder = ChatLoomDrawnRichTextHost.placeholder(entry) else { return false }
            registerText(entry, placeholder, id: id, at: point, scrolls: [], chrome: &chrome)
            if body == nil {
                body = chrome.body(placeholder, at: point, drawingSize: entry.size)
                body?.smooth = entry.smooth
                return body != nil
            }
            return chrome.add(id, placeholder, at: point, drawingSize: entry.size, smooth: entry.smooth) != nil
        case let .anchor(id, frame):
            chrome.anchor(id, frame)
            return true
        case let .group(element, children):
            return group(element, children: children, chrome: &chrome)
        }
    }

    static func placeAnimated(_ entry: ChatLoomDrawnRichTextHost.Entry, point: CGPoint, id: String, track: ChatLoomDrawnRichTextReveal.Track, chrome: inout ChatLoomDrawnChrome) -> Bool {
        guard let placeholder = ChatLoomDrawnRichTextHost.placeholder(entry) else { return false }
        let index = chrome.extras.parts.count
        guard chrome.add("~\(id)", placeholder, at: point, drawingSize: entry.size) != nil else { return false }
        var text = ChatLoomDrawnElement.rect(id, CGRect(origin: point, size: entry.size), color: .clear)
        text.custom = "rtReveal"
        let first = track.keyframes.first
        let last = track.keyframes.last
        text.extra = ["pi": .int(index), "th": .bool(track.thinking),
                      "rf": .int(first?.count ?? 0), "rt": .int(last?.count ?? 0),
                      "rd": .double(max(0, (last?.time ?? 0) - (first?.time ?? 0))), "rs": .int(last?.count ?? 0)]
        return chrome.element(text)
    }

    private static func registerText(_ entry: ChatLoomDrawnRichTextHost.Entry, _ placeholder: TextViewLayout, id: String, at origin: CGPoint,
                                     scrolls: [ChatLoomDrawnText.ScrollViewport], chrome: inout ChatLoomDrawnChrome) {
        let allowsSelection = scrolls.isEmpty && entry.isSelectable && !entry.isListMarker
        guard entry.links.isEmpty ? allowsSelection : true else { return }
        let item = chrome.rowItem as? ChatCompactTextItem
        let selectable = allowsSelection ? item?.richSelectable(entry, placeholder: placeholder, id: id) : nil
        if selectable == nil, !entry.links.isEmpty { item?.configureRichTextLinks(placeholder) }
        chrome.extras.texts.append(ChatLoomDrawnText(frame: CGRect(origin: origin, size: entry.size), layout: selectable ?? placeholder,
                                                     role: .other, selectable: selectable != nil, richText: entry, scrolls: scrolls))
    }

    private static func encode(_ children: [ChatLoomDrawnRichTextContent.Piece], origin: CGPoint, nested: Bool,
                               scrolls: [ChatLoomDrawnText.ScrollViewport], chrome: inout ChatLoomDrawnChrome) -> [Value]? {
        var values: [Value] = []
        for child in children {
            switch child {
            case let .element(leaf):
                guard leaf.valid, leaf.kind != .media, leaf.image == nil else { return nil }
                values.append(leaf.value(imageName: nil, key: 0))
            case let .text(entry, point, id):
                guard let placeholder = ChatLoomDrawnRichTextHost.placeholder(entry) else { return nil }
                let index = chrome.extras.parts.count
                let position = CGPoint(x: origin.x + point.x, y: origin.y + point.y)
                guard chrome.add("~\(id)", placeholder, at: position, drawingSize: entry.size) != nil else { return nil }
                registerText(entry, placeholder, id: id, at: position, scrolls: scrolls, chrome: &chrome)
                var text = ChatLoomDrawnElement.rect(id, CGRect(origin: point, size: entry.size), color: .clear)
                text.custom = "rtText"
                text.extra = entry.smooth ? ["pi": .int(index), "sm": .bool(true)] : ["pi": .int(index)]
                values.append(text.value(imageName: nil, key: 0))
            case let .anchor(id, frame):
                chrome.anchor(id, frame.offsetBy(dx: origin.x, dy: origin.y))
            case let .group(inner, kids):
                guard !nested, inner.custom == "rtScroll", inner.valid else { return nil }
                let innerOrigin = CGPoint(x: origin.x + inner.frame.minX, y: origin.y + inner.frame.minY)
                let viewport = (id: inner.id, frame: CGRect(origin: innerOrigin, size: inner.frame.size))
                guard let innerValues = encode(kids, origin: innerOrigin, nested: true, scrolls: scrolls + [viewport], chrome: &chrome) else { return nil }
                var container = inner
                container.extra["ch"] = .list(innerValues)
                values.append(container.value(imageName: nil, key: 0))
            }
        }
        return values
    }

    private static func group(_ element: ChatLoomDrawnElement, children: [ChatLoomDrawnRichTextContent.Piece], chrome: inout ChatLoomDrawnChrome) -> Bool {
        let scrolls: [ChatLoomDrawnText.ScrollViewport] = element.custom == "rtScroll" ? [(element.id, element.frame)] : []
        guard let values = encode(children, origin: element.frame.origin, nested: scrolls.isEmpty, scrolls: scrolls, chrome: &chrome) else { return false }
        var container = element
        container.extra["ch"] = .list(values)
        return chrome.element(container)
    }

    static func slideshow(_ first: Int, in layout: InstantPageV2Layout) -> InstantPageV2MediaPlaceholderItem? {
        for item in layout.items {
            switch item {
            case let .mediaPlaceholder(placeholder):
                if placeholder.slideshowMedias.first?.index == first { return placeholder }
            case let .details(details):
                if let inner = details.innerLayout, let found = slideshow(first, in: inner) { return found }
            default:
                break
            }
        }
        return nil
    }

#if DEBUG || LOOM_BENCH
    static func corpusPage(_ i: Int32) -> InstantPage {
        let blocks: [InstantPageBlock]
        switch i % 9 {
        case 0:
            blocks = [.header(.plain("Rich \(i)")), .paragraph(.concat([.plain("A paragraph with "), .bold(.plain("bold")), .plain(" and "), .italic(.plain("italic")), .plain(" words.")]))]
        case 1:
            blocks = [.paragraph(.plain("Items \(i)")), .list(items: [.text(.plain("First"), nil, nil), .text(.plain("Second"), nil, nil), .text(.plain("Third"), nil, nil)], ordered: false)]
        case 2:
            blocks = [.list(items: [.text(.plain("One \(i)"), "1.", nil), .text(.plain("Two"), "2.", nil)], ordered: true), .divider, .paragraph(.strikethrough(.plain("Struck")))]
        case 3:
            blocks = [.blockQuote(blocks: [.paragraph(.plain("Quoted \(i)"))], caption: .empty, collapsed: nil), .paragraph(.marked(.plain("Marked text")))]
        case 4:
            blocks = [.preformatted(text: .plain("let x = \(i)\nprint(x)"), language: nil), .paragraph(.fixed(.plain("inline code")))]
        case 6:
            blocks = [.details(title: .plain("Details \(i)"), blocks: [.paragraph(.plain("Hidden body"))], expanded: i % 2 == 0)]
        case 7:
            blocks = [.paragraph(.plain("Formula \(i)")), .formula(latex: "e^{i\\pi} + 1 = 0")]
        case 8:
            let wide = String(repeating: "column ", count: 12)
            let wideCell: (String) -> InstantPageTableCell = { text in
                InstantPageTableCell(text: .plain(text), header: false, alignment: .left, verticalAlignment: .top, colspan: 1, rowspan: 1)
            }
            blocks = [.table(title: .empty, rows: [InstantPageTableRow(cells: [wideCell(wide), wideCell(wide), wideCell("\(i)")])], bordered: true, striped: true, compact: false)]
        default:
            let cell: (String, Bool) -> InstantPageTableCell = { text, header in
                InstantPageTableCell(text: .plain(text), header: header, alignment: .left, verticalAlignment: .top, colspan: 1, rowspan: 1)
            }
            blocks = [.table(title: .empty, rows: [InstantPageTableRow(cells: [cell("Key", true), cell("Value", true)]), InstantPageTableRow(cells: [cell("A", false), cell("\(i)", false)])], bordered: true, striped: false, compact: false)]
        }
        return InstantPage(blocks: blocks, media: [:], isComplete: true, rtl: false, url: "", views: nil)
    }

    static let corpusRest = ProcessInfo.processInfo.environment["SCREENLAB_RICHDOC_CORPUS"]

    static func corpusMedia(_ i: Int32) -> (blocks: [InstantPageBlock], media: [MediaId: EngineMedia]) {
        let base = Int64(7_790_000) + Int64(i) * 10
        let caption = InstantPageCaption(text: .empty, credit: .empty)
        var media: [MediaId: EngineMedia] = [:]
        func photo(_ n: Int64, _ width: Int32, _ height: Int32) -> InstantPageBlock {
            let id = MediaId(namespace: Namespaces.Media.LocalImage, id: base + n)
            let representation = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width, height), resource: LocalFileMediaResource(fileId: base + n), progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
            media[id] = EngineMedia(TelegramMediaImage(imageId: id, representations: [representation], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: []))
            return .image(id: id, caption: caption, url: nil, webpageId: nil, spoiler: false)
        }
        func video(_ n: Int64) -> InstantPageBlock {
            let id = MediaId(namespace: Namespaces.Media.LocalFile, id: base + n)
            media[id] = EngineMedia(TelegramMediaFile(fileId: id, partialReference: nil, resource: LocalFileMediaResource(fileId: base + n), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: 2_000_000, attributes: [.Video(duration: 12, size: PixelDimensions(1280, 720), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)], alternativeRepresentations: []))
            return .video(id: id, caption: caption, autoplay: false, loop: false, spoiler: false)
        }
        let blocks: [InstantPageBlock]
        switch i % 5 {
        case 0: blocks = [.paragraph(.plain("Photo \(i)")), photo(1, 1280, 720)]
        case 1: blocks = [.paragraph(.plain("Video \(i)")), video(2), .paragraph(.plain("After the video"))]
        case 2: blocks = [.paragraph(.plain("Collage \(i)")), .collage(items: [photo(3, 800, 600), photo(4, 600, 800), photo(5, 800, 800)], caption: caption)]
        case 3: blocks = [.paragraph(.plain("Map \(i)")), .map(latitude: 25.2048 + Double(i) * 0.001, longitude: 55.2708, zoom: 15, dimensions: PixelDimensions(640, 240), caption: caption), .paragraph(.plain("After the map"))]
        default: blocks = [.paragraph(.plain("Slideshow \(i)")), .slideshow(items: [photo(6, 1280, 720), photo(7, 1280, 720)], caption: caption)]
        }
        return (blocks, media)
    }

    static func corpusText(_ i: Int32) -> (text: String, attributes: [MessageAttribute]) {
        guard let rest = corpusRest, i % 2 == 0 else {
            return ("", [RichTextMessageAttribute(instantPage: corpusPage(i), fullInstantPage: nil)])
        }
        func page(_ blocks: [InstantPageBlock], _ media: [MediaId: EngineMedia], _ complete: Bool) -> InstantPage {
            InstantPage(blocks: blocks, media: media, isComplete: complete, rtl: false, url: "", views: nil)
        }
        switch rest {
        case "media":
            let (blocks, media) = corpusMedia(i / 2)
            return ("", [RichTextMessageAttribute(instantPage: page(blocks, media, true), fullInstantPage: nil)])
        case "translate":
            let translated = page([.header(.plain("Übersetzt \(i)")), .paragraph(.plain("Ein übersetzter Absatz, der auf eine zweite Zeile umbricht."))], [:], true)
            return ("", [RichTextMessageAttribute(instantPage: corpusPage(i), fullInstantPage: nil),
                         TranslationMessageAttribute(text: "", entities: [], toLang: ChatBubbleCorpus.translationLang, instantPage: translated)])
        case "more":
            let short = page([.paragraph(.plain("A long document \(i) cut after the first paragraph"))], [:], false)
            return ("", [RichTextMessageAttribute(instantPage: short, fullInstantPage: nil)])
        case "unsupported":
            return ("", [RichTextMessageAttribute(instantPage: page([.paragraph(.plain("Before \(i)")), .unsupported, .paragraph(.plain("After"))], [:], true), fullInstantPage: nil)])
        case "stream":
            return ("", [RichTextMessageAttribute(instantPage: corpusPage(i), fullInstantPage: nil),
                         TypingDraftMessageAttribute(randomId: Int64(i), canStop: false, keepOnStop: false, isStopped: false)])
        default:
            return ("", [RichTextMessageAttribute(instantPage: corpusPage(i), fullInstantPage: nil)])
        }
    }
#endif
}

struct RichDraftRevealProgress {
    var cursor: Int = 0
    var draftCursors: [InstantPageV2RevealCostMap.DraftSegmentKey: Int] = [:]
}

let instantPageStreamRevealCursors = Atomic<[AnyHashable: RichDraftRevealProgress]>(value: [:])

extension RichDraftRevealProgress {
    static func initial(_ costMap: InstantPageV2RevealCostMap?) -> RichDraftRevealProgress {
        guard ChatLoomDrawnRichTextReveal.instant, let costMap else { return RichDraftRevealProgress() }
        return RichDraftRevealProgress(cursor: costMap.total, draftCursors: Dictionary(costMap.draftSegments.map { ($0.key, $0.cost) }, uniquingKeysWith: { $1 }))
    }
}

enum ChatLoomDrawnRichTextShowMore {
    static var loading: [MessageId: MetaDisposable] = [:]

}

enum ChatLoomDrawnRichTextReveal {
    static let instant = ProcessInfo.processInfo.environment["SCREENLAB_REVEAL_INSTANT"] == "1"
    struct Keyframe: Equatable {
        let time: Double
        let count: Int
    }

    struct Track {
        let keyframes: [Keyframe]
        let thinking: Bool
    }

    struct Plan {
        let pieces: [ChatLoomDrawnRichTextContent.Piece]
        let keyframes: [String: [Keyframe]]
    }

    enum Key: Hashable {
        case main
        case segment(InstantPageV2RevealCostMap.DraftSegmentKey)
    }

    struct Stream {
        let start: Double
        let initialCount: Int
        let initialLength: Int
        var observations: [(time: Double, length: Int)]
        var finalized: (time: Double, length: Int)?
        var latest: Int
        let noAnimate: Bool
    }

    static let frame: Double = 1.0 / 60.0
    static let sampleEvery = 3
    static let horizon: Double = 10
    static let durationMultiplier: Double = 10.0
    static let fullCount = Int(Int32.max)
    static let freedLifetime: Double = 300

    static var scheduled: [AnyHashable: Double] = [:]
    private static var blankLayout: TextViewLayout?

    static func blank() -> TextViewLayout? {
        if let blankLayout { return blankLayout }
        let font = NSFont.normal(.text)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: " ", attributes: [.font: font, .foregroundColor: NSColor.clear]))
        let height = ceil(font.ascender - font.descender)
        let entry = ChatLoomDrawnRichTextHost.Entry(lines: [line], origins: [CGPoint(x: 0, y: height)], size: CGSize(width: 1, height: 1),
                                                    lineHeight: height, string: NSAttributedString(string: " ", attributes: [.font: font, .foregroundColor: NSColor.clear]))
        blankLayout = ChatLoomDrawnRichTextHost.placeholder(entry)
        return blankLayout
    }

    static func simulate(_ stream: Stream, now: Double) -> (samples: [Keyframe], complete: Bool) {
        if stream.noAnimate { return ([Keyframe(time: 0, count: stream.latest)], true) }
        let controller = TextRevealController(initialRevealedCount: stream.initialCount, initialLength: stream.initialLength, durationMultiplier: durationMultiplier)
        var index = 0
        var finalizedApplied = false
        func apply(_ t: Double) {
            while index < stream.observations.count, stream.observations[index].time <= t {
                controller.observeUpdate(latestLength: stream.observations[index].length, at: stream.observations[index].time)
                index += 1
            }
            if !finalizedApplied, let finalized = stream.finalized, finalized.time <= t {
                controller.finalize(finalLength: finalized.length)
                finalizedApplied = true
            }
        }
        var t = stream.start
        var guardCount = 0
        while t < now, guardCount < 1_000_000 {
            apply(t)
            _ = controller.tick(now: t)
            t += frame
            guardCount += 1
        }
        t = max(t, now)
        var samples: [Keyframe] = []
        var step = 0
        while true {
            apply(t)
            let (count, complete) = controller.tick(now: t)
            let caughtUp = count >= controller.latestLength
            if step % sampleEvery == 0 || complete || caughtUp {
                samples.append(Keyframe(time: max(0, t - now), count: count))
            }
            if complete { return (samples, true) }
            if caughtUp, stream.finalized == nil { return (samples, false) }
            if t - now >= horizon { return (samples, false) }
            t += frame
            step += 1
        }
    }

    static func topIndex(_ id: String) -> Int? {
        guard id.hasPrefix("rt") else { return nil }
        let rest = id.dropFirst(2)
        guard let dot = rest.firstIndex(of: ".") else { return nil }
        return Int(rest[rest.startIndex ..< dot])
    }

    static func pieceId(_ piece: ChatLoomDrawnRichTextContent.Piece) -> String? {
        switch piece {
        case let .element(element): return element.id
        case let .text(_, _, id): return id
        case let .group(element, _): return element.id
        case .anchor: return nil
        }
    }

    static func characters(_ reveal: InstantPageV2ItemReveal) -> Int? {
        switch reveal {
        case .full: return fullCount
        case .hidden: return 0
        case let .clipText(count): return count
        case .details, .table: return nil
        }
    }

    static func observed(_ previous: [Key: Stream], _ updated: [Key: Stream]) -> Bool {
        guard previous.count == updated.count else { return true }
        for (key, stream) in updated {
            guard let old = previous[key] else { return true }
            if old.observations.count != stream.observations.count || old.latest != stream.latest
                || (old.finalized == nil) != (stream.finalized == nil) || old.noAnimate != stream.noAnimate {
                return true
            }
        }
        return false
    }

}
