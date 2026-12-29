import Foundation; import LoomCore
import FoundationUtils; import TelegramTheme; import Colors
import ChatInputText
import LoomUI

public final class TelegramTextLayout {
    public typealias Shape = TextSystem.AttributedParagraphShape
    public typealias Cutouts = TextSystem.AttributedParagraphOptions.Cutouts

    public struct Quote {
        public let frame: CGRect
        public let range: NSRange
        public let colors: LoomQuoteColors
        public let isCode: Bool
        public let header: LoomCoreTextBackend.LabelLayout?

        public init(frame: CGRect, range: NSRange, colors: LoomQuoteColors, isCode: Bool, header: LoomCoreTextBackend.LabelLayout?) {
            self.frame = frame
            self.range = range
            self.colors = colors
            self.isCode = isCode
            self.header = header
        }
    }

    public struct EmbeddedItem {
        public let range: NSRange
        public let rect: CGRect
        public let value: Any

        public init(range: NSRange, rect: CGRect, value: Any) {
            self.range = range
            self.rect = rect
            self.value = value
        }
    }

    public static let quoteHeaderHeight: CGFloat = 20

    public let label: LoomCoreTextBackend.Label
    public let value: ChatTextValue
    public let drawnOrigins: [CGPoint]
    public private(set) lazy var interactions = TextViewInteractions()
    public private(set) var mayItems = true
    public private(set) var alwaysStaticItems = false
    public private(set) var strokeLinks = false
    public private(set) var spoilerColor: PlatformColor? = presentation.colors.text
    public private(set) var selectText = presentation.colors.selectText
    public final class Selection {
        public var selectedRange = (range: NSRange(location: NSNotFound, length: 0), anchor: 0)
    }
    public private(set) lazy var selection = Selection()

    public func selectable(interactions: TextViewInteractions = .init(), mayItems: Bool = true, alwaysStaticItems: Bool = false,
                           strokeLinks: Bool = false, spoilerColor: PlatformColor? = presentation.colors.text,
                           selectText: PlatformColor = presentation.colors.selectText, replacing previous: TelegramTextLayout? = nil) -> TelegramTextLayout {
        self.interactions = interactions
        self.mayItems = mayItems
        self.alwaysStaticItems = alwaysStaticItems
        self.strokeLinks = strokeLinks
        self.spoilerColor = spoilerColor
        self.selectText = selectText
        if let previous, previous.label.string.utf16.elementsEqual(label.string.utf16) { selection = previous.selection }
        return self
    }

    public let shape: Shape
    public let quotes: [Quote]
    public let embeddedItems: [EmbeddedItem]
    public let cutouts: Cutouts
    public let isBigEmoji: Bool
    private let centersOnlyFirstLine: Bool
    private let storedSize: CGSize

    public var size: CGSize { storedSize }
    public var lines: [Shape.Line] { shape.lines }
    public var hasCutout: Bool { cutouts.topLeading != nil || cutouts.topTrailing != nil || cutouts.bottomTrailing != nil }
    public var isTruncated: Bool { shape.truncated }

    public convenience init(_ label: LoomCoreTextBackend.Label, width: CGFloat = .greatestFiniteMagnitude, lineLimit: Int = 0, alignment: LoomTextAlignment = .leading,
                truncation: LoomTextTruncation = .end, cutouts: Cutouts = .init(), lineSpacing: CGFloat? = nil,
                truncationColor: PlatformColor? = nil, isBigEmoji: Bool = false, centersOnlyFirstLine: Bool = false, value: ChatTextValue? = nil) {
        self.init(label, paragraph: .init(label), embedded: [], width: width, lineLimit: lineLimit, alignment: alignment, truncation: truncation, cutouts: cutouts,
                  lineSpacing: lineSpacing, truncationColor: truncationColor, isBigEmoji: isBigEmoji, centersOnlyFirstLine: centersOnlyFirstLine, value: value)
    }

    init(_ label: LoomCoreTextBackend.Label, paragraph: TextSystem.AttributedParagraph, embedded: [Any],
         width: CGFloat, lineLimit: Int = 0, alignment: LoomTextAlignment = .leading,
         truncation: LoomTextTruncation = .end, cutouts: Cutouts = .init(), lineSpacing: CGFloat? = nil,
         truncationColor: PlatformColor? = nil, isBigEmoji: Bool = false, centersOnlyFirstLine: Bool = false,
         value: ChatTextValue? = nil, quote: ((Shape.Block) -> Quote)? = nil) {
        var options = TextSystem.AttributedParagraphOptions()
        options.rules = .textView
        options.lineLimit = lineLimit
        options.lineSpacing = lineSpacing
        options.cutouts = cutouts
        switch truncation {
        case .start: options.truncation = .start
        case .middle: options.truncation = .middle
        case .end: options.truncation = .end
        }
        options.truncationColor = truncationColor?.cgColor
        options.penFlush = Self.flush(alignment)
        options.embeddedPixelScale = System.backingScale
        if label.length > 0, label.firstFont == nil {
            options.defaultFont = .normal(.text)
        }
        if isBigEmoji {
            options.baselineOffset = 2
            options.glyphOffset = -4
        }

        let shape = paragraph.shape(width: width, options: options)
        let contentWidth = (cutouts.topLeading?.width ?? 0) > 0 ? shape.lines.reduce(shape.size.width) { max($0, $1.frame.maxX) } : shape.size.width
        let size = CGSize(width: contentWidth, height: shape.size.height)
        self.label = label
        self.shape = shape
        self.storedSize = size
        if let value, value.string.utf16.elementsEqual(label.string.utf16) {
            self.value = value
        } else {
            self.value = ChatPlainTextValue(label.string, foreground: { label.foreground(at: $0).map { PlatformColor($0) } })
        }
        self.quotes = quote.map { shape.blocks.map($0) } ?? []
        let origins = Self.origins(shape, size, cutouts, centersOnlyFirstLine, nil)
        let rawOrigins = cutouts.topLeading != nil && !centersOnlyFirstLine ? shape.glyphOrigins() : origins
        self.embeddedItems = shape.embeddedItems.compactMap { item in
            let dx = origins[item.line].x - rawOrigins[item.line].x
            return embedded.indices.contains(item.index) ? EmbeddedItem(range: item.range, rect: item.rect.offsetBy(dx: dx, dy: 0), value: embedded[item.index]) : nil
        }
        self.cutouts = cutouts
        self.isBigEmoji = isBigEmoji
        self.centersOnlyFirstLine = centersOnlyFirstLine
        drawnOrigins = zip(origins, shape.lines).map { CGPoint(x: $0.x, y: $1.frame.minY) }
    }

    public convenience init(_ quoted: LoomCoreTextBackend.QuotedParagraph, embedded: [Any], width: CGFloat,
                lineLimit: Int = 0, cutouts: Cutouts = .init(), alignment: LoomTextAlignment = .leading, isBigEmoji: Bool = false,
                centersOnlyFirstLine: Bool = false, value: ChatTextValue? = nil) {
        self.init(quoted.label, paragraph: quoted.paragraph, embedded: embedded, width: width, lineLimit: lineLimit, alignment: alignment,
                  cutouts: cutouts, isBigEmoji: isBigEmoji, centersOnlyFirstLine: centersOnlyFirstLine, value: value) { block in
            let quote = quoted.quotes[block.index]
            return Quote(frame: block.frame, range: block.firstLine, colors: .init(main: quote.main, secondary: quote.secondary, tertiary: quote.tertiary),
                         isCode: quote.style.code, header: quote.header)
        }
    }

    public func ink(at index: Int) -> PlatformColor? {
        label.foreground(at: index).map { PlatformColor($0) }
    }

    public func glyphOrigins(drawingSize: CGSize? = nil) -> [CGPoint] {
        Self.origins(shape, size, cutouts, centersOnlyFirstLine, drawingSize)
    }

    private static func origins(_ shape: Shape, _ size: CGSize, _ cutouts: Cutouts, _ centersOnlyFirstLine: Bool, _ drawingSize: CGSize?) -> [CGPoint] {
        let target = drawingSize ?? (size != shape.size ? size : nil)
        var origins = shape.glyphOrigins(drawingSize: target)
        if let cutout = cutouts.topLeading, cutout.width > 0 {
            let width = (drawingSize ?? size).width
            for index in origins.indices where shape.lines[index].flush == 1 && shape.lines[index].frame.minX == cutout.width {
                origins[index].x = max(cutout.width, min(origins[index].x - cutout.width, width - shape.lines[index].frame.width))
            }
        }
        guard centersOnlyFirstLine else { return origins }
        let left = round(((drawingSize ?? size).width - size.width) / 2)
        for index in origins.indices.dropFirst() {
            origins[index].x = left + shape.lines[index].frame.minX
        }
        return origins
    }

    private static func flush(_ alignment: LoomTextAlignment) -> CGFloat {
        switch alignment {
        case .center: return 0.5
        case .trailing: return 1
        default: return 0
        }
    }
}
