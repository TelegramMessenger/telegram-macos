import Foundation; import PlatformServices
import ChatCore
import InlineStickerLayer
import InstantPageRendering
import LoomCore
import Colors; import FoundationUtils
import InputView
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramMediaResources
import TelegramMedia
import TelegramTheme
import HostedRows

public final class ChatLoomDrawnRichTextHost {
    public struct Link {
        public let item: InstantPageUrlItem
        public let displayed: String

        public var type: LinkType {
            if item.url.hasPrefix("@") || item.url.hasPrefix("tg://user?id=") { return .username }
            if item.url.hasPrefix("#") || item.url.hasPrefix("$") { return .hashtag }
            if item.url.hasPrefix("/") { return .command }
            if item.url.hasPrefix("mailto:") { return .email }
            return .plain
        }

        public var copyText: String {
            if item.tonAddress != nil || item.url.hasPrefix("tg://user?id=") { return displayed }
            if item.url.hasPrefix("mailto:") { return String(item.url.dropFirst("mailto:".count)) }
            if item.url.hasPrefix("tel:") { return String(item.url.dropFirst("tel:".count)) }
            return item.url
        }
    }

    public typealias Emoji = (range: NSRange, id: String, rect: CGRect)
    public typealias Spoiler = (range: NSRange, rect: CGRect)

    public final class Entry {
        private let layout: (Entry) -> LoomHostTextLayout?
        private lazy var host = layout(self)
        public let origins: [CGPoint]
        public let size: CGSize
        public let lineHeight: CGFloat
        public let label: LoomCoreTextBackend.Label
        public let fills: [(rect: CGRect, color: LoomColor)]
        public let links: [(range: NSRange, value: InstantPageUrlItem)]
        public let emojis: [Emoji]
        public let spoilers: [Spoiler]
        public let spoilerColor: LoomColor?
        public let onSpoilerReveal: (() -> Void)?
        public let smooth: Bool
        public var isListMarker = false
        public var isSelectable = true
        public var excludedRects: [CGRect] = []

        public init(origins: [CGPoint], size: CGSize, lineHeight: CGFloat, label: LoomCoreTextBackend.Label,
             fills: [(rect: CGRect, color: LoomColor)] = [], links: [(range: NSRange, value: InstantPageUrlItem)] = [],
             emojis: [Emoji] = [], spoilers: [Spoiler] = [], spoilerColor: LoomColor? = nil,
             onSpoilerReveal: (() -> Void)? = nil, smooth: Bool = false, layout: ((Entry) -> LoomHostTextLayout?)? = nil) {
            self.smooth = smooth
            self.layout = layout ?? {
                label.hostLayout(lines: [label.line], origins: $0.origins, size: $0.size, lineHeight: $0.lineHeight, paletteIdentity: 0, fills: $0.fills,
                                 spoilers: $0.spoilers, spoilerColor: $0.spoilerColor, emojis: $0.emojis, onSpoilerReveal: $0.onSpoilerReveal)
            }
            self.origins = origins
            self.size = CGSize(width: max(1, ceil(size.width)), height: max(1, ceil(size.height)))
            self.lineHeight = lineHeight
            self.label = label
            self.fills = fills
            self.links = links
            self.emojis = emojis
            self.spoilers = spoilers
            self.spoilerColor = spoilerColor
            self.onSpoilerReveal = onSpoilerReveal
        }

        public func link(at point: CGPoint) -> (Link, NSRange, CGRect)? {
            guard !links.isEmpty, let host else { return nil }
            for (line, origin) in zip(host.lines, origins) {
                let metrics = line.metrics
                let lineFrame = CGRect(x: origin.x, y: origin.y - metrics.ascent, width: metrics.width, height: metrics.ascent + metrics.descent)
                guard lineFrame.contains(point) else { continue }
                let lineRange = line.stringRange
                for link in links {
                    let range = NSIntersectionRange(link.range, lineRange)
                    guard range.length > 0 else { continue }
                    let start = line.offset(at: range.location)
                    let end = line.offset(at: NSMaxRange(range))
                    let rect = CGRect(x: origin.x + min(start, end), y: lineFrame.minY, width: abs(end - start), height: lineFrame.height)
                    guard rect.contains(point) else { continue }
                    let displayed = (label.string as NSString).substring(with: link.range)
                    return (Link(item: link.value, displayed: displayed), link.range, rect)
                }
            }
            return nil
        }

        public func linkRanges(id: String) -> [(range: NSRange, target: String)] {
            links.enumerated().map { ($0.element.range, "\(id)#\($0.offset)") }
        }

        public func drawingSource(mayItems: Bool = true) -> ChatHostSelectableText? {
            guard lineHeight.isFinite, lineHeight > 0, origins.allSatisfy({ $0.x.isFinite && $0.y.isFinite }), let host else { return nil }
            let placeholder = LoomCoreTextBackend.Label(spans: [.init("\u{200B}", font: nil)], color: nil)
            let source = ChatHostSelectableText(host: host, label: placeholder, interactions: TextViewInteractions(),
                                                mayItems: mayItems)
            source.richDrawingEntry = self
            return source
        }
    }

    public static func prebuilt(_ source: ChatDrawnSelectableText, id: String, palette: Int) -> (layout: LoomHostTextLayout, links: [String: ChatLoomTextBubble.Link])? {
        guard let source = source as? ChatHostSelectableText, let entry = source.richDrawingEntry else { return nil }
        let ranges = entry.linkRanges(id: id)
        let links = zip(ranges, entry.links).map { range, link in
            (range.target, ChatLoomTextBubble.Link(value: link.value, range: link.range, layout: source))
        }
        return (source.host.withLinks(ranges, paletteIdentity: palette), Dictionary(uniqueKeysWithValues: links))
    }
}

enum ChatLoomDrawnRichTextImages {
    private static let cache = ChatLoomDrawnCache<String, LoomPixelImage>(limit: 128)

    static func cached(_ key: String, _ make: () -> LoomPixelImage?) -> LoomPixelImage? {
        cache.value(key, make)
    }

    static func named(_ name: String, color: PlatformColor) -> LoomPixelImage? {
        cached("n|\(name)|\(color.argb)|\(System.backingScale)") {
            TelegramVectorIcons.named(name)?.precomposed(color)
        }
    }

    static func tinted(_ icon: LoomPixelImage, size: CGSize, color: PlatformColor) -> LoomPixelImage? {
        cached("t|\(ObjectIdentifier(icon).hashValue)|\(size.width)x\(size.height)|\(color.argb)|\(System.backingScale)") {
            size.width.isZero || size.height.isZero ? nil : generateMaskedFillImage(size, mask: icon, color: color)
        }
    }

}

public final class ChatLoomDrawnRichTextRefresh {
    private struct Handler {
        weak var owner: AnyObject?
        let handle: (HostedRowItem) -> Void
    }

    private static var handlers: [Handler] = []

    public static func register(_ owner: AnyObject, _ handle: @escaping (HostedRowItem) -> Void) {
        handlers = handlers.filter { $0.owner != nil && $0.owner !== owner }
        handlers.append(Handler(owner: owner, handle: handle))
    }

    public static func invalidate(_ item: HostedRowItem) {
        handlers = handlers.filter { $0.owner != nil }
        for handler in handlers { handler.handle(item) }
    }

    public static func observe(_ highlight: InstantPageCodeHighlight<LoomShapedLine>, item: HostedRowItem) {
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
        let image: LoomPixelImage
        let key: String
        init(_ image: LoomPixelImage, key: String) {
            self.image = image
            self.key = key
        }
    }

    private static let table = NSMapTable<AnyObject, Box>(keyOptions: .weakMemory, valueOptions: .strongMemory)
    private static let lock = NSLock()

    static func image(for owner: AnyObject, key: String, _ make: () -> LoomPixelImage?) -> LoomPixelImage? {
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

public struct ChatLoomDrawnRichTextContent {
    public indirect enum Piece {
        case element(ChatLoomDrawnElement)
        case text(ChatLoomDrawnRichTextHost.Entry, CGPoint, String)
        case anchor(String, CGRect)
        case group(ChatLoomDrawnElement, [Piece])
    }

    public struct BleedClip {
        public let rect: CGRect
        public let corners: LoomImageOptions

        public init(rect: CGRect, corners: LoomImageOptions) {
            self.rect = rect
            self.corners = corners
        }
    }

    public static let chevronSize = CGSize(width: 18, height: 18)
    public static let quoteChevronSize: CGFloat = 22
    public static let mediaBoxRadius: CGFloat = 8
    public static let pressedAlpha: CGFloat = 0.8

    public let theme: InstantPageTheme
    public struct PhotoSource {
        public let message: Message
        public let account: Account
        public let copyProtected: Bool

        public init(message: Message, account: Account, copyProtected: Bool) {
            self.message = message
            self.account = account
            self.copyProtected = copyProtected
        }
    }

    public let item: HostedRowItem?
    public let photo: PhotoSource?
    public let hostsMedia: Bool
    public let clip: BleedClip?
    public let spoilersRevealed: Bool
    public var pieces: [Piece] = []
    public var buttons: [InstantPageInlineButtonAttachment] = []
    public var codes: [String] = []
    public var thinking: Set<String> = []
    public var smoothing = true
    private var buttonBase = 0
    private var codeBase = 0
    private var scope: String
    private var local = 0

    public init(theme: InstantPageTheme, item: HostedRowItem? = nil, photo: PhotoSource? = nil, hostsMedia: Bool = false,
         clip: BleedClip? = nil, scope: String = "rt", spoilersRevealed: Bool = false) {
        self.theme = theme
        self.item = item
        self.photo = photo
        self.hostsMedia = hostsMedia
        self.clip = clip
        self.scope = scope
        self.spoilersRevealed = spoilersRevealed
    }

    public var hasText: Bool {
        func containsText(_ piece: Piece) -> Bool {
            switch piece {
            case .text: return true
            case let .group(_, children): return children.contains(where: containsText)
            default: return false
            }
        }
        return pieces.contains(where: containsText)
    }

    public var hasDrawable: Bool {
        func containsDrawable(_ piece: Piece) -> Bool {
            switch piece {
            case .text, .element: return true
            case let .group(_, children): return children.contains(where: containsDrawable)
            case .anchor: return false
            }
        }
        return pieces.contains(where: containsDrawable)
    }

    private mutating func nextId() -> String {
        local += 1
        return "\(scope)\(local)"
    }

    private mutating func appendText(origins: [CGPoint], size: CGSize, lineHeight: CGFloat, label: LoomCoreTextBackend.Label,
                                     fills: [(rect: CGRect, color: LoomColor)] = [], links: [(range: NSRange, value: InstantPageUrlItem)] = [],
                                     emojis: [ChatLoomDrawnRichTextHost.Emoji] = [], spoilers: [ChatLoomDrawnRichTextHost.Spoiler] = [],
                                     excludedRects: [CGRect] = [], smooth: Bool = false, isListMarker: Bool = false,
                                     isSelectable: Bool = true, at point: CGPoint, layout: ((ChatLoomDrawnRichTextHost.Entry) -> LoomHostTextLayout?)? = nil) {
        let scale = System.backingScale
        let aligned = CGPoint(x: floorToScreenPixels(scale, point.x), y: floorToScreenPixels(scale, point.y))
        let dx = point.x - aligned.x, dy = point.y - aligned.y
        var reveal: (() -> Void)?
        if !spoilers.isEmpty, let item = item as? any ChatDrawnRichTextRow {
            reveal = { [weak item] in item?.revealRichTextSpoilers() }
        }
        let entry = ChatLoomDrawnRichTextHost.Entry(origins: origins.map { CGPoint(x: $0.x + dx, y: $0.y + dy) },
                                                    size: CGSize(width: size.width + dx, height: size.height + dy), lineHeight: lineHeight, label: label,
                                                    fills: fills.map { (rect: $0.rect.offsetBy(dx: dx, dy: dy), color: $0.color) }, links: links,
                                                    emojis: emojis.map { ($0.range, $0.id, $0.rect.offsetBy(dx: dx, dy: dy)) },
                                                    spoilers: spoilers.map { ($0.range, $0.rect.offsetBy(dx: dx, dy: dy)) },
                                                    spoilerColor: spoilers.isEmpty ? nil : theme.textCategories.paragraph.color.cgColor,
                                                    onSpoilerReveal: reveal, smooth: smooth, layout: layout)
        entry.isListMarker = isListMarker
        entry.isSelectable = isSelectable && !isListMarker
        entry.excludedRects = excludedRects.map { $0.offsetBy(dx: dx, dy: dy) }
        pieces.append(.text(entry, aligned, nextId()))
    }

    private mutating func rect(_ frame: CGRect, color: PlatformColor, radius: CGFloat = 0, corners: ChatLoomDrawnElement.Corners? = nil) {
        var element = ChatLoomDrawnElement.rect(nextId(), frame, color: color, radius: radius)
        element.continuous = false
        element.corners = corners
        pieces.append(.element(element))
    }

    private mutating func image(_ image: LoomPixelImage, frame: CGRect) {
        let id = nextId()
        pieces.append(.element(ChatLoomDrawnGeneratedImages.element(id, image, frame)))
    }

    private mutating func chevron(center: CGPoint, color: PlatformColor, expanded: Bool) {
        var element = ChatLoomDrawnElement.rect(nextId(), CGRect(x: center.x - 5, y: center.y - 2.5, width: 10, height: 5), color: color)
        element.custom = "rtChevron"
        element.extra = ["s": .double(expanded ? -1 : 1)]
        pieces.append(.element(element))
    }

    private mutating func sub() -> ChatLoomDrawnRichTextContent {
        let id = nextId()
        var content = ChatLoomDrawnRichTextContent(theme: theme, item: item, photo: photo, hostsMedia: false,
                                                  scope: "\(id).", spoilersRevealed: spoilersRevealed)
        content.buttonBase = buttonBase + buttons.count
        content.codeBase = codeBase + codes.count
        content.smoothing = smoothing
        return content
    }

    private mutating func absorb(_ content: ChatLoomDrawnRichTextContent) {
        buttons += content.buttons
        codes += content.codes
        smoothing = content.smoothing
    }

    private mutating func tableBorder(_ frame: CGRect, radius: CGFloat, color: PlatformColor) {
        var border = ChatLoomDrawnElement.rect(nextId(), frame.insetBy(dx: -0.5, dy: -0.5), color: .clear, radius: radius > 0 ? radius + 0.5 : 0)
        border.continuous = false
        border.borderColor = color
        border.borderWidth = 1
        pieces.append(.element(border))
    }

    public mutating func map(_ layout: InstantPageV2Layout, at origin: CGPoint) -> Bool {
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
        let colored = item.codeHighlight?.lines
        if let highlight = item.codeHighlight {
            if let lines = colored {
                guard lines.count == item.lines.count else { return false }
            } else if let owner = self.item {
                ChatLoomDrawnRichTextRefresh.observe(highlight, item: owner)
            }
        }
        let lines = item.lines.enumerated().map { colored?[$0.offset] ?? $0.element.line }
        var origins: [CGPoint] = []
        var fills: [(rect: CGRect, color: LoomColor)] = []
        var emojis: [ChatLoomDrawnRichTextHost.Emoji] = []
        var spoilers: [ChatLoomDrawnRichTextHost.Spoiler] = []
        var excludedRects: [CGRect] = []
        var inline: [(InstantPageInlineButtonAttachment, CGRect)] = []
        var formulas: [(LoomPixelImage, CGRect)] = []
        for line in item.lines {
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
        item.text.links(in: NSRange(location: 0, length: item.text.length)) { value, range in
            if range.length > 0,
               !spoilers.contains(where: { NSIntersectionRange($0.range, range).length > 0 }) { links.append((range, value)) }
        }
        let size = CGSize(width: item.frame.width, height: max(item.frame.height, item.lines.last.map { $0.frame.maxY } ?? 0))
        let label = item.label
        appendText(origins: origins, size: size, lineHeight: item.lines[0].frame.height, label: label,
                   fills: fills, links: links, emojis: emojis, spoilers: spoilers, excludedRects: excludedRects,
                   isSelectable: isSelectable, at: origin) {
            label.hostLayout(lines: lines, origins: $0.origins, size: $0.size, lineHeight: $0.lineHeight, paletteIdentity: 0, fills: $0.fills,
                             spoilers: $0.spoilers, spoilerColor: $0.spoilerColor, emojis: $0.emojis, onSpoilerReveal: $0.onSpoilerReveal)
        }
        smoothing = System.backingScale == 1
        for (attachment, frame) in inline {
            guard button(attachment, frame: frame, isInline: true) else { return false }
        }
        for (image, frame) in formulas {
            self.image(image, frame: frame)
        }
        return true
    }

    public static func formulaImage(_ attachment: InstantPageMathAttachment) -> LoomPixelImage? {
        let image = attachment.rendered.image
        return ChatLoomDrawnRichTextCache.image(for: attachment, key: "\(image.size.width)x\(image.size.height)") {
            image.cgImage
        }
    }

    private mutating func formula(_ formula: InstantPageV2FormulaItem, at origin: CGPoint) -> Bool {
        guard let image = Self.formulaImage(formula.attachment) else { return true }
        let frame = formula.frame.offsetBy(dx: origin.x, dy: origin.y)
        guard formula.isScrollable else {
            self.image(image, frame: formula.imageFrame.offsetBy(dx: frame.minX, dy: frame.minY))
            return true
        }
        var content = sub()
        content.image(image, frame: formula.imageFrame)
        var scroll = ChatLoomDrawnElement.rect(nextId(), frame, color: .clear)
        scroll.custom = "rtScroll"
        scroll.continuous = false
        scroll.extra = ["cw": .double(Double(max(formula.scrollContentSize.width, formula.imageFrame.maxX)))]
        pieces.append(.group(scroll, content.pieces))
        return true
    }

    private mutating func clippedBar(_ bar: CGRect, container: CGRect, radius: CGFloat, color: PlatformColor) -> Bool {
        guard radius > 0 else {
            rect(bar, color: color)
            return true
        }
        let trailing = abs(bar.maxX - container.maxX) < 0.01 && abs(bar.minX - container.minX) >= 0.01
        guard abs(bar.minY - container.minY) < 0.01, abs(bar.maxY - container.maxY) < 0.01, bar.height >= radius * 2,
              trailing || abs(bar.minX - container.minX) < 0.01 else { return false }
        var element = ChatLoomDrawnElement.rect(nextId(), bar, color: color, radius: radius)
        element.custom = "rtBar"
        element.extra = ["trailing": .bool(trailing)]
        pieces.append(.element(element))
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
            let label = LoomCoreTextBackend.Label(header, font: .medium(.text), color: block.headerColor.cgColor)
            let line = label.line
            let bounds = line.glyphBounds
            let baseline = CGPoint(x: 8, y: headerRect.height / 2 + bounds.height / 2 - 1)
            appendText(origins: [baseline], size: headerRect.size, lineHeight: headerRect.height, label: label, smooth: smoothing, isSelectable: false, at: headerRect.origin)
            if let icon = ChatLoomDrawnRichTextImages.named("Icon_CopyCode", color: block.headerColor) {
                let size = icon.backingSize
                image(icon, frame: CGRect(x: headerRect.maxX - size.width - 6, y: headerRect.minY + (headerRect.height - size.height) / 2,
                                          width: size.width, height: size.height))
            }
            pieces.append(.anchor("richtext:code:\(codeBase + codes.count)", headerRect))
            codes.append(block.textItem.text.string)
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
            let font = LoomFont.normal(theme.textCategories.paragraph.font.size)
            let label = LoomCoreTextBackend.Label(text, font: font, color: marker.color.cgColor)
            let baseline = CGPoint(x: 0, y: frame.height / 2 + (font.ascender + font.descender) / 2)
            appendText(origins: [baseline], size: frame.size, lineHeight: frame.height, label: label, smooth: smoothing, isListMarker: true, at: frame.origin)
        case let .checklist(checked, colors):
            if checked {
                rect(frame, color: colors.background, radius: 5)
                let icon = TelegramThemeHooks.shared.image(.iconPollSelected)
                let checkFrame = frame.size.bounds.focus(icon.size).offsetBy(dx: frame.minX, dy: frame.minY)
                var check = ChatLoomDrawnElement.rect(nextId(), checkFrame, color: colors.foreground)
                check.custom = "rtMaskPanel"
                check.extra = ["mn": .string("icon.pollSelected")]
                pieces.append(.element(check))
            } else {
                var outline = ChatLoomDrawnElement.rect(nextId(), frame.insetBy(dx: 0.5, dy: 0.5), color: .clear, radius: 4.5)
                outline.continuous = false
                outline.borderColor = colors.border
                outline.borderWidth = 1
                pieces.append(.element(outline))
            }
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

    public static func scrollerThumbId(_ scrollId: String) -> String {
        scrollId + ".thumb"
    }

    public static func viewportCorners(_ cell: CGRect, outer: CGRect, radius: CGFloat) -> ChatLoomDrawnElement.Corners {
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
            var content = sub()
            guard content.map(title, at: CGPoint(x: base.x + titleFrame.minX, y: base.y + titleFrame.minY)) else { return false }
            pieces += content.pieces
            absorb(content)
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
                tableBorder(outer, radius: clamped, color: table.borderColor)
            }
            for cell in table.cells {
                guard let sub = cell.subLayout else { continue }
                var content = self.sub()
                guard content.map(sub, at: CGPoint(x: grid.x + cell.frame.minX, y: grid.y + cell.frame.minY)) else { return false }
                pieces += content.pieces
                absorb(content)
            }
            return true
        }
        let lineWidth: CGFloat = 1
        let viewport = CGRect(x: grid.x + lineWidth / 2, y: grid.y + table.outerFrame.minY, width: table.frame.width - lineWidth, height: table.outerFrame.height)
        let local = CGPoint(x: -viewport.minX, y: -viewport.minY)
        var content = sub()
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
            var cellContent = content.sub()
            guard cellContent.map(sub, at: CGPoint(x: grid.x + local.x + cell.frame.minX, y: grid.y + local.y + cell.frame.minY)) else { return false }
            content.pieces += cellContent.pieces
            content.absorb(cellContent)
        }
        var scroll = ChatLoomDrawnElement.rect(nextId(), viewport, color: .clear, radius: radius)
        scroll.custom = "rtScroll"
        scroll.continuous = false
        scroll.extra = ["cw": .double(Double(table.contentSize.width - lineWidth))]
        pieces.append(.group(scroll, content.pieces))
        absorb(content)
        if table.bordered {
            tableBorder(viewport, radius: radius, color: table.borderColor)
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

    public static func corners(of rect: CGRect, in outer: CGRect, radius: CGFloat) -> ChatLoomDrawnElement.Corners? {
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
            target = sub()
        } else {
            target = self
        }
        let offset = pressed ? CGPoint(x: -frame.minX, y: -frame.minY) : .zero
        let local = frame.offsetBy(dx: offset.x, dy: offset.y)
        if let fill = colors.fill, !attachment.isEmojiOnly {
            target.rect(local, color: fill, radius: local.height / 2)
        }
        let label = attachment.labelString.buttonLabel(color: colors.label)
        if label.length != 0 {
            let emojiRanges = attachment.labelString.spans.compactMap { $0.emoji == nil ? nil : $0.range }
            let labelOrigin = instantPageButtonLabelOrigin(attachment: attachment, frame: frame)
            var emojis: [ChatLoomDrawnRichTextHost.Emoji] = []
            for (range, item) in zip(emojiRanges, attachment.labelEmojiItems) {
                let color = item.emoji.color ?? colors.label
                if let id = ChatLoomDrawnInlineEmoji.register(InlineStickerItem(source: .attribute(item.emoji)), textColor: color) {
                    emojis.append((range, id, item.frame.offsetBy(dx: labelOrigin.x - frame.minX, dy: labelOrigin.y - frame.minY)))
                }
            }
            let line = label.line
            let ink = line.inkBounds
            let y = !ink.isNull && !ink.isInfinite && ink.height > 0
                ? frame.midY + ink.midY
                : labelOrigin.y + attachment.ascent - attachment.verticalPadding
            var fills: [(rect: CGRect, color: LoomColor)] = []
            let strikeY = floor(frame.midY)
            attachment.labelString.strikes { range in
                let lower = line.offset(at: range.location)
                let upper = line.offset(at: range.location + range.length)
                let width = abs(upper - lower)
                guard width > 0 else { return }
                fills.append((CGRect(x: labelOrigin.x + min(lower, upper) - frame.minX, y: strikeY - frame.minY, width: width, height: 1), colors.label.cgColor))
            }
            target.appendText(origins: [CGPoint(x: labelOrigin.x - frame.minX, y: y - frame.minY)], size: frame.size,
                              lineHeight: frame.height, label: label, fills: fills, emojis: emojis, smooth: !isInline && smoothing, isSelectable: false, at: local.origin)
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
        pieces.append(.anchor(ChatLoomDrawnRichText.buttonAnchorId(buttonBase + buttons.count), frame))
        buttons.append(attachment)
        return true
    }

    private mutating func bandRow(_ unsupported: InstantPageV2UnsupportedItem, at origin: CGPoint) -> Bool {
        let frame = unsupported.frame.offsetBy(dx: origin.x, dy: origin.y)
        guard frame.width > 0, frame.height > 0 else { return true }
        let layout = unsupported.layout
        let bounds = CGRect(origin: .zero, size: frame.size)
        var band = ChatLoomDrawnElement.rect(nextId(), frame, color: .clear)
        var labels = sub()
        for label in [layout.titleLayout, layout.subtitleLayout, layout.actionLayout] {
            guard let label else { return false }
            let lines = label.lines, text = label.label
            labels.appendText(origins: label.origins, size: label.size, lineHeight: label.size.height, label: text, isSelectable: false, at: .zero) {
                text.hostLayout(lines: lines, origins: $0.origins, size: $0.size, lineHeight: $0.lineHeight, paletteIdentity: 0, fills: $0.fills,
                                 spoilers: $0.spoilers, spoilerColor: $0.spoilerColor, emojis: $0.emojis, onSpoilerReveal: $0.onSpoilerReveal)
            }
        }
        band.custom = "rtBand"
        band.extra = [
            "row": ChatLoomDrawnRecord.rect(layout.rowRect(in: bounds)), "icon": ChatLoomDrawnRecord.rect(layout.iconRect(in: bounds)),
            "pill": ChatLoomDrawnRecord.rect(layout.pillRect(in: bounds)),
            "labelGap": .double(layout.labelGap), "lineGap": .double(layout.lineGap), "scale": .double(System.backingScale),
            "titleColor": .string(layout.titleColor), "subtitleColor": .string(layout.subtitleColor), "actionColor": .string(layout.actionColor)
        ]
        if let icon = layout.flatIcon {
            band.extra["flatIcon"] = .string(ChatLoomDrawnGeneratedImages.name(icon))
        } else if let plane = TelegramThemeHooks.shared.image(.iconUnsupportedForeground).cgImage {
            band.extra["plane"] = .string(ChatLoomDrawnGeneratedImages.name(plane))
        }
        if layout.isFlat { band.extra["pillColor"] = .string(layout.pillColor) }
        pieces.append(.group(band, labels.pieces))
        let pill = layout.pillRect(in: unsupported.frame).offsetBy(dx: origin.x, dy: origin.y)
        if pill.width > 0, pill.height > 0 {
            pieces.append(.anchor("richtext:unsupported", pill))
        }
        return true
    }

    private func bleedCorners(_ frame: CGRect) -> LoomImageOptions? {
        guard let clip, frame.minX < clip.rect.minX + 0.5 || frame.maxX > clip.rect.maxX - 0.5 else { return nil }
        func touches(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) < 1 }
        let top = touches(frame.minY, clip.rect.minY)
        let bottom = touches(frame.maxY, clip.rect.maxY)
        let left = touches(frame.minX, clip.rect.minX)
        let right = touches(frame.maxX, clip.rect.maxX)
        return LoomImageOptions(topLeft: top && left ? clip.corners.topLeft : 0, topRight: top && right ? clip.corners.topRight : 0,
                            bottomLeft: bottom && left ? clip.corners.bottomLeft : 0, bottomRight: bottom && right ? clip.corners.bottomRight : 0)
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
            } else if let file = media.media as? TelegramMediaFile, file.isVideo || file.isAnimated,
                      let still = videoStill(media, file: file, frame: frame, square: square, bleed: nil, hidden: false) {
                fields["image"] = .string(still)
                if !(photo?.message.containsSecretMedia ?? true) {
                    fields["player"] = .string(Self.videoArgument(media.index, square: square, round: file.isInstantVideo))
                }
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
        let asFile = isFile || (media.media as? TelegramMediaFile).map(Self.isDocument) == true
        if !isFile, let name = photoImage(media, frame: frame, square: square, bleed: bleed, spoiler: hidden) {
            var element = ChatLoomDrawnElement.source(id, name, frame, mode: "stretch")
            element.extra["pc"] = .bool(photo?.copyProtected == true)
            if media.media is TelegramMediaImage, !hidden {
                element.extra["rtPhoto"] = .int(media.index)
            }
            pieces.append(.element(element))
            if hidden {
                let corners = bleed ?? LoomImageOptions(radius: square ? 0 : .cornerRadius)
                pieces.append(.element(ChatLoomDrawnWebpageMedia.spoilerElement(id + ".spoiler", frame: frame, corners: corners, pill: nil, icon: nil)))
            }
        } else if let file = media.media as? TelegramMediaFile, item is any ChatDrawnRichDocumentRow,
                  asFile || file.isMusic || file.isVoice {
            var element = ChatLoomDrawnElement.rect(id, frame, color: .clear)
            element.extra[asFile ? "rtFile" : "rtAudio"] = .int(media.index)
            pieces.append(.element(element))
        } else if !isFile, media.media is TelegramMediaMap, let host = item as? any ChatDrawnRichDocumentRow {
            if let name = mapImage(media, frame: frame, bleed: bleed) {
                pieces.append(.element(.source(id, name, frame, mode: "stretch")))
            } else {
                rect(frame, color: theme.codeBlockBackgroundColor, radius: square ? 0 : .cornerRadius)
            }
            let pin = host.presentation.icons[.chatMapPin]
            pieces.append(.element(ChatLoomDrawnGeneratedImages.element(id + ".pin", pin, frame.roundedCenter(pin.backingSize))))
        } else if !isFile, let file = media.media as? TelegramMediaFile, file.isVideo || file.isAnimated,
                  let still = videoStill(media, file: file, frame: frame, square: square, bleed: bleed, hidden: hidden) {
            var element = ChatLoomDrawnElement.source(id, still, frame, mode: "stretch")
            element.extra["pc"] = .bool(photo?.copyProtected == true)
            pieces.append(.element(element))
            if hidden {
                let corners = file.isInstantVideo ? LoomImageOptions(radius: frame.width / 2) : bleed ?? LoomImageOptions(radius: square ? 0 : .cornerRadius)
                pieces.append(.element(ChatLoomDrawnWebpageMedia.spoilerElement(id + ".spoiler", frame: frame, corners: corners, pill: nil, icon: nil)))
            } else if !(photo?.message.containsSecretMedia ?? true) {
                pieces.append(.element(.media(id + ".player", kind: "rt", argument: Self.videoArgument(media.index, square: square, round: file.isInstantVideo), frame)))
                if !file.isAnimated, !file.isInstantVideo, let badge = durationBadge(file, frame: frame) {
                    pieces.append(.element(.source(id + ".duration", badge.name, badge.frame, mode: "stretch")))
                }
            }
        } else if !isFile, let file = media.media as? TelegramMediaFile, Self.hostsSticker(file), item is any ChatDrawnRichDocumentRow {
            pieces.append(.element(.media(id, kind: "rt", argument: "sticker.\(media.index)", frame)))
        } else {
            rect(frame, color: theme.codeBlockBackgroundColor, radius: square ? 0 : .cornerRadius)
        }
        let revealable = media.media is TelegramMediaImage || (media.media as? TelegramMediaFile).map { $0.isVideo || $0.isAnimated } == true
        let action = hidden && revealable ? "reveal" : asFile ? "file" : "media"
        if !asFile || !(item is any ChatDrawnRichDocumentRow) {
            pieces.append(.anchor("richtext:\(action):\(media.index)", frame))
        }
        return true
    }

    static func hostsSticker(_ file: TelegramMediaFile) -> Bool {
        file.isAnimatedSticker || file.isVideoSticker || file.isStaticSticker || file.mimeType == "image/webp"
    }

    static func isDocument(_ file: TelegramMediaFile) -> Bool {
        !(file.isVideo || file.isAnimated || file.isMusic || file.isVoice || hostsSticker(file))
    }

    static func videoArgument(_ index: Int, square: Bool, round: Bool) -> String {
        "video.\(index).\(round ? 2 : square ? 1 : 0)"
    }

    private func mapImage(_ media: InstantPageMedia, frame: CGRect, bleed: LoomImageOptions?) -> String? {
        guard let host = item as? any ChatDrawnRichDocumentRow, let message = host.message,
              let (_, parameters) = ChatDrawnRowsHooks.shared.richDocumentMediaConfig(host)(media.media, frame.size, media.index, false),
              let map = parameters as? ChatMediaMapLayoutParameters, let resource = map.resource as? MapSnapshotMediaResource else { return nil }
        var arguments = map.arguments
        if let bleed {
            arguments = TransformImageArguments(corners: bleed, imageSize: arguments.imageSize, boundingSize: arguments.boundingSize)
        }
        let account = host.context.account
        let token = "\(ChatLoomDrawnWebpage.messageToken(message))_rtmap\(media.index)_\(resource.latitude)_\(resource.longitude)_\(resource.width)x\(resource.height)_\(ChatLoomDrawnWebpage.argumentsToken(arguments))"
        return ChatLoomDrawnWebpage.store(ChatLoomDrawnWebpage.imagePrefix + token, .transform(signal: { _ in
            chatMapSnapshotImage(account: account, resource: resource)
        }, arguments: arguments))
    }

    private func videoStill(_ media: InstantPageMedia, file: TelegramMediaFile, frame: CGRect, square: Bool, bleed: LoomImageOptions?, hidden: Bool) -> String? {
        guard let photo else { return nil }
        let size = frame.size
        let round = file.isInstantVideo
        let dimensions = file.dimensions?.size ?? size
        let corners = round ? LoomImageOptions(radius: size.width / 2) : bleed ?? LoomImageOptions(radius: square ? 0 : .cornerRadius)
        let arguments = ChatLoomDrawnWebpageMedia.previewArguments(dimensions, in: size, corners: corners, blur: !round)
        let parent = photo.message.withUpdatedMedia([file])
        let account = photo.account
        let secret = hidden || photo.message.containsSecretMedia
        let token = "\(ChatLoomDrawnWebpage.messageToken(photo.message))_rtv\(media.index)_\(file.fileId.id)_\(secret)_\(ChatLoomDrawnWebpage.argumentsToken(arguments))"
        let reference = FileMediaReference.message(message: MessageReference(parent), media: file)
        return ChatLoomDrawnWebpage.store(ChatLoomDrawnWebpage.imagePrefix + token, .transform(signal: { scale in
            secret ? chatSecretMessageVideo(account: account, fileReference: reference, scale: scale)
                : chatMessageVideo(account: account, fileReference: reference, scale: scale)
        }, arguments: arguments))
    }

    private func durationBadge(_ file: TelegramMediaFile, frame: CGRect) -> (name: ChatLoomDrawnWebpage.Label, frame: CGRect)? {
        guard let duration = file.duration, duration > 0, let photo else { return nil }
        let text = String.durationTransformed(elapsed: Int(duration))
        let layout = LoomCoreTextBackend.LabelLayout(.init(text, font: .normal(.text), color: .white), width: frame.width, alignment: .center)
        let size = NSMakeSize(layout.size.width + 10, layout.size.height + 6)
        guard size.width + 12 <= frame.width, size.height + 12 <= frame.height else { return nil }
        let name = ChatLoomDrawnWebpage.store("\(ChatLoomDrawnWebpage.imagePrefix)dur:\(ChatLoomDrawnWebpage.messageToken(photo.message)):\(size.width)x\(size.height):\(text)", .duration(layout))
        return (name, CGRect(x: frame.minX + 6, y: frame.minY + 6, width: size.width, height: size.height))
    }

    private func photoImage(_ media: InstantPageMedia, frame: CGRect, square: Bool, bleed: LoomImageOptions?, spoiler: Bool) -> String? {
        guard let photo else { return nil }
        if !spoiler, let file = media.media as? TelegramMediaFile,
           ((file.mimeType == "image/webp" && file.isSticker && !file.isAnimated && !file.isVideo && !file.isVoice && !file.isMusic) ? file.elapsedSize <= 512 * 1024 : file.isStaticSticker),
           !file.isAnimatedSticker, !file.isVideoSticker, !file.isWebm {
            return ChatLoomDrawnWebpage.staticSticker(file, id: "", frame: frame, account: photo.account, small: false).name
        }
        guard let image = media.media as? TelegramMediaImage else { return nil }
        let size = frame.size
        let dimensions = image.representationForDisplayAtSize(PixelDimensions(size))?.dimensions.size ?? size
        let corners = bleed ?? LoomImageOptions(radius: square ? 0 : .cornerRadius)
        let arguments = ChatLoomDrawnWebpageMedia.previewArguments(dimensions, in: size, corners: corners, blur: true)
        let message = photo.message
        let parent = message.withUpdatedMedia([image])
        let account = photo.account
        let hidden = spoiler || message.containsSecretMedia
        let automatic = (item as? any ChatDrawnRichDocumentRow)?.richDocumentDownload.isDownloable(parent) == true
            && (!LockdownContentPolicy.restrictsAutomaticMedia || LockdownContentPolicy.trusts(parent))
        let token = "\(ChatLoomDrawnWebpage.messageToken(message))_rt\(media.index)_\(image.imageId.id)_\(hidden)_\(automatic)_\(ChatLoomDrawnWebpage.argumentsToken(arguments))"
        return ChatLoomDrawnWebpage.store(ChatLoomDrawnWebpage.imagePrefix + token, .transform(signal: { scale in
            let reference = ImageMediaReference.message(message: MessageReference(parent), media: image)
            return hidden ? chatSecretPhoto(account: account, imageReference: reference, scale: scale)
                : chatMessagePhoto(account: account, imageReference: reference, scale: scale, autoFetchFullSize: automatic)
        }, arguments: arguments))
    }
}

public enum ChatLoomDrawnRichText {
    public static let showMoreTopInset: CGFloat = 2
    private static let buttonAnchorPrefix = "richtext:button:"

    public static func buttonAnchorId(_ index: Int) -> String {
        buttonAnchorPrefix + String(index)
    }

    public static func buttonIndex(anchorId: String) -> Int? {
        guard anchorId.hasPrefix(buttonAnchorPrefix) else { return nil }
        return Int(anchorId.dropFirst(buttonAnchorPrefix.count))
    }

    public static func buttonAnchor(at point: CGPoint, in anchors: [(id: String, frame: CGRect)]) -> Int? {
        anchors.last(where: { $0.frame.contains(point) }).flatMap { buttonIndex(anchorId: $0.id) }
    }

    public static func place(_ piece: ChatLoomDrawnRichTextContent.Piece, body: inout ChatLoomTextBubble.Text?, chrome: inout ChatLoomDrawnChrome) -> Bool {
        switch piece {
        case let .element(element):
            if let index = element.extra["rtFile"]?.asInt, let host = chrome.rowItem as? any ChatDrawnRichDocumentRow {
                return addFile(index, element: element, host: host, to: &chrome)
            }
            if let index = element.extra["rtAudio"]?.asInt, let host = chrome.rowItem as? any ChatDrawnRichDocumentRow {
                return addAudio(index, element: element, host: host, to: &chrome)
            }
            guard chrome.element(element) else { return false }
            if let index = element.extra["rtPhoto"]?.asInt, let host = chrome.rowItem as? any ChatDrawnRichDocumentRow,
               let message = host.message, let photo = host.richMedia(index)?.media as? TelegramMediaImage {
                let rect = element.frame.focus(CGSize(width: 40, height: 40)).offsetBy(dx: element.frame.minX, dy: element.frame.minY)
                return ChatLoomDrawnRichMediaStatus.addPhoto(photo, message: message.withUpdatedMedia([photo]), slot: "rt\(index)", frame: rect, id: element.id + ".status", to: &chrome)
            }
            return true
        case let .text(entry, point, id):
            let row = chrome.rowItem as? any ChatDrawnRichTextRow
            guard let source = entry.drawingSource(mayItems: row?.richTextMayItems ?? true) else { return false }
            registerText(entry, source, row: row, id: id, at: point, scrolls: [], chrome: &chrome)
            if body == nil {
                body = chrome.body(source, at: point, drawingSize: entry.size)
                body?.smooth = entry.smooth
                return body != nil
            }
            return chrome.add(id, source, at: point, drawingSize: entry.size, smooth: entry.smooth) != nil
        case let .anchor(id, frame):
            chrome.anchor(id, frame)
            return true
        case let .group(element, children):
            return group(element, children: children, chrome: &chrome)
        }
    }

    public static func placeAnimated(_ entry: ChatLoomDrawnRichTextHost.Entry, point: CGPoint, id: String, track: ChatLoomDrawnRichTextReveal.Track, chrome: inout ChatLoomDrawnChrome) -> Bool {
        guard let source = entry.drawingSource() else { return false }
        let index = chrome.extras.parts.count
        guard chrome.add("~\(id)", source, at: point, drawingSize: entry.size) != nil else { return false }
        var text = ChatLoomDrawnElement.rect(id, CGRect(origin: point, size: entry.size), color: .clear)
        text.custom = "rtReveal"
        let first = track.keyframes.first
        let last = track.keyframes.last
        text.extra = ["pi": .int(index), "th": .bool(track.thinking),
                      "rf": .int(first?.count ?? 0), "rt": .int(last?.count ?? 0),
                      "rd": .double(max(0, (last?.time ?? 0) - (first?.time ?? 0))), "rs": .int(last?.count ?? 0)]
        return chrome.element(text)
    }

    private static func registerText(_ entry: ChatLoomDrawnRichTextHost.Entry, _ source: ChatHostSelectableText, row: (any ChatDrawnRichTextRow)?, id: String, at origin: CGPoint,
                                     scrolls: [ChatLoomDrawnText.ScrollViewport], chrome: inout ChatLoomDrawnChrome) {
        let allowsSelection = source.mayItems && scrolls.isEmpty && entry.isSelectable && !entry.isListMarker
        guard allowsSelection || !entry.links.isEmpty else { return }
        row?.configureRichTextLinks(source.interactions)
        let selectable = allowsSelection ? row?.richSelectable(entry, source: source, id: id) : nil
        chrome.extras.texts.append(ChatLoomDrawnText(frame: CGRect(origin: origin, size: entry.size), layout: selectable ?? source,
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
                let row = chrome.rowItem as? any ChatDrawnRichTextRow
                guard let source = entry.drawingSource(mayItems: row?.richTextMayItems ?? true) else { return nil }
                let index = chrome.extras.parts.count
                let position = CGPoint(x: origin.x + point.x, y: origin.y + point.y)
                guard chrome.add("~\(id)", source, at: position, drawingSize: entry.size) != nil else { return nil }
                registerText(entry, source, row: row, id: id, at: position, scrolls: scrolls, chrome: &chrome)
                var text = ChatLoomDrawnElement.rect(id, CGRect(origin: point, size: entry.size), color: .clear)
                text.custom = "rtText"
                text.extra = entry.smooth ? ["pi": .int(index), "sm": .bool(true)] : ["pi": .int(index)]
                values.append(text.value(imageName: nil, key: 0))
            case let .anchor(id, frame):
                chrome.anchor(id, frame.offsetBy(dx: origin.x, dy: origin.y))
            case let .group(inner, kids):
                guard inner.valid, inner.custom == "rtBand" || (!nested && inner.custom == "rtScroll") else { return nil }
                let innerOrigin = CGPoint(x: origin.x + inner.frame.minX, y: origin.y + inner.frame.minY)
                let viewport = (id: inner.id, frame: CGRect(origin: innerOrigin, size: inner.frame.size))
                let innerScrolls = inner.custom == "rtScroll" ? scrolls + [viewport] : scrolls
                guard let innerValues = encode(kids, origin: innerOrigin, nested: true, scrolls: innerScrolls, chrome: &chrome) else { return nil }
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

    public static func slideshow(_ first: Int, in layout: InstantPageV2Layout) -> InstantPageV2MediaPlaceholderItem? {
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
}

public struct RichDraftRevealProgress {
    public var cursor: Int = 0
    public var draftCursors: [InstantPageV2RevealCostMap.DraftSegmentKey: Int] = [:]

    public init(cursor: Int = 0, draftCursors: [InstantPageV2RevealCostMap.DraftSegmentKey: Int] = [:]) {
        self.cursor = cursor
        self.draftCursors = draftCursors
    }
}

public let instantPageStreamRevealCursors = Atomic<[AnyHashable: RichDraftRevealProgress]>(value: [:])

public enum ChatLoomDrawnRichTextShowMore {
    public static var loading: [MessageId: MetaDisposable] = [:]
}

public enum ChatLoomDrawnRichTextReveal {
    public struct Keyframe: Equatable {
        public let time: Double
        public let count: Int

        public init(time: Double, count: Int) {
            self.time = time
            self.count = count
        }
    }

    public struct Track {
        public let keyframes: [Keyframe]
        public let thinking: Bool

        public init(keyframes: [Keyframe], thinking: Bool) {
            self.keyframes = keyframes
            self.thinking = thinking
        }
    }

    public struct Plan {
        public let pieces: [ChatLoomDrawnRichTextContent.Piece]
        public let keyframes: [String: [Keyframe]]

        public init(pieces: [ChatLoomDrawnRichTextContent.Piece], keyframes: [String: [Keyframe]]) {
            self.pieces = pieces
            self.keyframes = keyframes
        }
    }

    public enum Key: Hashable {
        case main
        case segment(InstantPageV2RevealCostMap.DraftSegmentKey)
    }

    public struct Stream {
        public let start: Double
        public let initialCount: Int
        public let initialLength: Int
        public var observations: [(time: Double, length: Int)]
        public var finalized: (time: Double, length: Int)?
        public var latest: Int
        public let noAnimate: Bool

        public init(
            start: Double,
            initialCount: Int,
            initialLength: Int,
            observations: [(time: Double, length: Int)],
            finalized: (time: Double, length: Int)? = nil,
            latest: Int,
            noAnimate: Bool
        ) {
            self.start = start
            self.initialCount = initialCount
            self.initialLength = initialLength
            self.observations = observations
            self.finalized = finalized
            self.latest = latest
            self.noAnimate = noAnimate
        }
    }

    public static let frame: Double = 1.0 / 60.0
    public static let sampleEvery = 3
    public static let horizon: Double = 10
    public static let durationMultiplier: Double = 10.0
    public static let fullCount = Int(Int32.max)
    public static let freedLifetime: Double = 300

    public static var scheduled: [AnyHashable: Double] = [:]
    private static let blankLayout: ChatHostSelectableText? = {
        let font = LoomFont.normal(.text)
        let label = LoomCoreTextBackend.Label(" ", font: font, color: .clear)
        let height = ceil(font.ascender - font.descender)
        let entry = ChatLoomDrawnRichTextHost.Entry(origins: [CGPoint(x: 0, y: height)], size: CGSize(width: 1, height: 1),
                                                    lineHeight: height, label: label)
        return entry.drawingSource()
    }()

    public static func blank() -> ChatHostSelectableText? {
        blankLayout
    }

    public static func simulate(_ stream: Stream, now: Double) -> (samples: [Keyframe], complete: Bool) {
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

    public static func topIndex(_ id: String) -> Int? {
        guard id.hasPrefix("rt") else { return nil }
        let rest = id.dropFirst(2)
        guard let dot = rest.firstIndex(of: ".") else { return nil }
        return Int(rest[rest.startIndex ..< dot])
    }

    public static func pieceId(_ piece: ChatLoomDrawnRichTextContent.Piece) -> String? {
        switch piece {
        case let .element(element): return element.id
        case let .text(_, _, id): return id
        case let .group(element, _): return element.id
        case .anchor: return nil
        }
    }

    public static func characters(_ reveal: InstantPageV2ItemReveal) -> Int? {
        switch reveal {
        case .full: return fullCount
        case .hidden: return 0
        case let .clipText(count): return count
        case .details, .table: return nil
        }
    }

    public static func observed(_ previous: [Key: Stream], _ updated: [Key: Stream]) -> Bool {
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
