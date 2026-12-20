import Cocoa
import TGUIKit
import LoomUI
import InputTextView

public protocol ChatDrawnSelectableText: AnyObject {
    var attributedString: NSAttributedString { get }
    var selectedRange: TextSelectedRange { get set }
    var interactions: TextViewInteractions { get }
    var mayItems: Bool { get }
    var alwaysStaticItems: Bool { get }
    var toolTipRects: [NSRect] { get }
    var layoutSize: NSSize { get }
    func clearSelect()
    func selectAll(at point: NSPoint)
    func selectWord(at point: NSPoint)
    func link(at point: NSPoint) -> (Any, LinkType, NSRange, NSRect)?
    func formattedDate(at point: NSPoint) -> (TextViewFormattedDateData, NSRect)?
    func drawnSelectedRange(startPoint: NSPoint, currentPoint: NSPoint) -> NSRange
    func drawnCharacterIndex(at point: NSPoint) -> Int
    func drawnSelectionRects(size: CGSize) -> [CGRect]
}

enum ChatTextSelectionGranularity: Equatable {
    case character
    case word
    case paragraph

    init(clickCount: Int) {
        if clickCount >= 3 {
            self = .paragraph
        } else if clickCount == 2 {
            self = .word
        } else {
            self = .character
        }
    }

    func unit(in string: NSAttributedString, at index: Int) -> NSRange {
        let index = min(max(0, index), string.length - 1)
        switch self {
        case .character:
            return NSMakeRange(index, 1)
        case .word:
            return string.doubleClick(at: index)
        case .paragraph:
            return ChatHostSelectableText.paragraphRange(string, at: index)
        }
    }
}

extension ChatDrawnSelectableText {
    func drawnSelectedRange(startPoint: NSPoint, currentPoint: NSPoint, granularity: ChatTextSelectionGranularity, anchor: NSPoint?) -> NSRange {
        let range = drawnSelectedRange(startPoint: startPoint, currentPoint: currentPoint)
        let string = attributedString
        guard granularity != .character, string.length > 0 else { return range }
        var lower: Int?
        var upper: Int?
        func include(_ unit: NSRange) {
            guard unit.location != NSNotFound else { return }
            lower = min(lower ?? unit.location, unit.location)
            upper = max(upper ?? NSMaxRange(unit), NSMaxRange(unit))
        }
        if range.location != NSNotFound, range.length > 0 {
            include(granularity.unit(in: string, at: range.location))
            include(granularity.unit(in: string, at: NSMaxRange(range) - 1))
        }
        if let anchor {
            let index = drawnCharacterIndex(at: anchor)
            if index >= 0, index < string.length {
                include(granularity.unit(in: string, at: index))
            }
        }
        guard let lower, let upper, upper > lower else { return range }
        return NSMakeRange(lower, min(upper, string.length) - lower)
    }
}

extension TextViewLayout: ChatDrawnSelectableText {
    public func drawnSelectedRange(startPoint: NSPoint, currentPoint: NSPoint) -> NSRange {
        selectedRange(startPoint: layoutPoint(startPoint), currentPoint: layoutPoint(currentPoint))
    }

    public func drawnCharacterIndex(at point: NSPoint) -> Int {
        findCharacterIndex(at: layoutPoint(point))
    }

    private func layoutPoint(_ point: NSPoint) -> NSPoint {
        let index = findIndex(location: point)
        guard index >= 0, index < lines.count else { return point }
        let line = lines[index]
        guard line.isRTL, blockQuotes.contains(where: { $0.frame.contains(line.frame.origin) }) else { return point }
        return point.offsetBy(dx: ChatLoomDrawnHostText.rtlQuoteInset, dy: 0)
    }

    public func drawnSelectionRects(size: CGSize) -> [CGRect] {
        ChatLoomDrawnRowMotion.selectionRects(self, size: size)
    }
}

final class ChatHostSelectableText: ChatDrawnSelectableText {
    let host: LoomHostTextLayout
    let attributedString: NSAttributedString
    let interactions: TextViewInteractions
    let mayItems: Bool
    let alwaysStaticItems: Bool
    fileprivate var relink: Relink?
    let selectText: NSColor
    var selectedRange: TextSelectedRange
    private(set) var toolTipRects: [NSRect] = []
    private var glyphInk: LoomHostGlyphInk?

    var layoutSize: NSSize { host.size }

    init(host: LoomHostTextLayout, string: NSAttributedString, interactions: TextViewInteractions, mayItems: Bool = true, alwaysStaticItems: Bool = false, selectText: NSColor? = nil, disableTooltips: Bool = false) {
        let selectText = selectText ?? TextSelectedRange().color
        self.selectText = selectText
        self.selectedRange = TextSelectedRange(color: selectText)
        self.host = host
        self.attributedString = string
        self.interactions = interactions
        self.mayItems = mayItems
        self.alwaysStaticItems = alwaysStaticItems
        guard !disableTooltips else { return }
        let plain = string.string as NSString
        string.enumerateAttribute(.link, in: NSRange(location: 0, length: string.length), options: []) { value, range, _ in
            guard let value, interactions.resolveLink(value) != plain.substring(with: range) else { return }
            for index in host.lines.indices {
                let line = host.lines[index]
                let lineRange = Self.range(of: line)
                let part = NSIntersectionRange(range, lineRange)
                guard part.length != 0 else { continue }
                let left = part.location != lineRange.location ? floor(CTLineGetOffsetForStringIndex(line, part.location, nil)) : 0
                let right = ceil(CTLineGetOffsetForStringIndex(line, NSMaxRange(part), nil))
                toolTipRects.append(NSMakeRect(host.origins[index].x + left, host.origins[index].y - host.lineHeight, right - left, host.lineHeight))
            }
        }
    }

    private static func range(of line: CTLine) -> NSRange {
        let range = CTLineGetStringRange(line)
        return NSRange(location: range.location, length: range.length)
    }

    private func lineIndex(_ location: NSPoint) -> Int {
        guard !host.lines.isEmpty else { return -1 }
        if location.y == .greatestFiniteMagnitude { return host.lines.count - 1 }
        if location.y == 0 { return 0 }
        let height = host.lineHeight
        let y = location.y + 5 + height / 2
        var closest = 0
        var distance = CGFloat.greatestFiniteMagnitude
        for (index, origin) in host.origins.enumerated() {
            if y >= origin.y && y < origin.y + height { return index }
            let d = abs(y - (origin.y + height / 2))
            if d < distance {
                distance = d
                closest = index
            }
        }
        return closest
    }

    private func characterIndex(at point: NSPoint) -> Int {
        let index = lineIndex(point)
        guard index != -1 else { return -1 }
        let line = host.lines[index]
        let x = point.x - host.origins[index].x
        guard CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)) > x else { return -1 }
        let charIndex = CTLineGetStringIndexForPosition(line, NSPoint(x: x, y: point.y))
        return charIndex == attributedString.length ? charIndex - 1 : charIndex
    }

    private func attribute(at point: NSPoint) -> (attributes: [NSAttributedString.Key: Any], range: NSRange, line: Int, ascent: CGFloat, height: CGFloat)? {
        let index = lineIndex(point)
        guard index != -1, attributedString.length > 0 else { return nil }
        let line = host.lines[index]
        var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
        let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
        let x = point.x - host.origins[index].x
        guard width > x, x >= 0 else { return nil }
        let pos = min(max(0, CTLineGetStringIndexForPosition(line, NSPoint(x: x, y: point.y))), attributedString.length - 1)
        var range = NSRange(location: NSNotFound, length: 0)
        let attributes = attributedString.attributes(at: pos, effectiveRange: &range)
        return (attributes, range, index, ascent, ceil(ascent + ceil(descent) + leading))
    }

    private func rect(_ hit: (attributes: [NSAttributedString.Key: Any], range: NSRange, line: Int, ascent: CGFloat, height: CGFloat)) -> NSRect {
        let line = host.lines[hit.line]
        let start = CTLineGetOffsetForStringIndex(line, hit.range.location, nil)
        let end = CTLineGetOffsetForStringIndex(line, NSMaxRange(hit.range), nil)
        return NSMakeRect(start + host.origins[hit.line].x, host.origins[hit.line].y, end - start, hit.height)
    }

    func link(at point: NSPoint) -> (Any, LinkType, NSRange, NSRect)? {
        guard let hit = attribute(at: point), let link = hit.attributes[.link] else { return nil }
        let type = interactions.makeLinkType((link, attributedString.attributedSubstring(from: hit.range).string))
        return (link, type, hit.range, rect(hit))
    }

    func formattedDate(at point: NSPoint) -> (TextViewFormattedDateData, NSRect)? {
        guard let hit = attribute(at: point), let data = hit.attributes[TextInputAttributes.formattedDate] as? TextViewFormattedDateData else { return nil }
        return (data, rect(hit))
    }

    func clearSelect() {
        selectedRange.range = NSMakeRange(NSNotFound, 0)
    }

    func selectAll(at point: NSPoint) {
        let index = characterIndex(at: point)
        guard index != -1 else { return }
        selectedRange = TextSelectedRange(range: ChatHostSelectableText.paragraphRange(attributedString, at: index), color: selectText, def: true)
    }

    func selectWord(at point: NSPoint) {
        let index = characterIndex(at: point)
        guard index != -1 else { return }
        if let range = ChatHostSelectableText.wordRange(attributedString, at: index) {
            selectedRange = TextSelectedRange(range: range, color: selectText, def: true)
        } else {
            selectedRange = TextSelectedRange(color: selectText)
        }
    }

    func drawnCharacterIndex(at point: NSPoint) -> Int {
        characterIndex(at: point)
    }

    func drawnSelectedRange(startPoint: NSPoint, currentPoint: NSPoint) -> NSRange {
        var selected = NSMakeRange(NSNotFound, 0)
        guard currentPoint.x != -1, currentPoint.y != -1, startPoint.x != -1, startPoint.y != -1, !host.lines.isEmpty else { return selected }
        let first = lineIndex(startPoint)
        let current = lineIndex(currentPoint)
        let dif = abs(first - current)
        let reversed = current < first
        var i = first
        while reversed ? i >= current : i <= current {
            let line = host.lines[i]
            let lineRange = CTLineGetStringRange(line)
            let pen = host.origins[i].x
            var startIndex = CTLineGetStringIndexForPosition(line, startPoint.offsetBy(dx: -pen, dy: 0))
            var endIndex = CTLineGetStringIndexForPosition(line, currentPoint.offsetBy(dx: -pen, dy: 0))
            if dif > 0 {
                if i != current { endIndex = lineRange.length + lineRange.location }
                if i != first { startIndex = lineRange.location }
                if reversed {
                    if i == first {
                        endIndex = startIndex
                        startIndex = lineRange.location
                    }
                    if i == current {
                        startIndex = endIndex
                        endIndex = lineRange.length + lineRange.location
                    }
                }
            }
            if startIndex > endIndex { swap(&startIndex, &endIndex) }
            if abs(startIndex - endIndex) > 0 && (selected.location == NSNotFound || selected.location > startIndex) {
                selected.location = startIndex
            }
            selected.length += endIndex - startIndex
            i += reversed ? -1 : 1
        }
        return selected
    }

    func drawnSelectionRects(size: CGSize) -> [CGRect] {
        var less = selectedRange.range
        guard less.location != NSNotFound, !host.lines.isEmpty else { return [] }
        var rects: [CGRect] = []
        let height = host.lineHeight
        for (index, line) in host.lines.enumerated() {
            let lineRange = Self.range(of: line)
            guard lineRange.intersection(less) != nil else { continue }
            let begin = less.location
            let length = min(lineRange.length + lineRange.location - begin, less.length)
            less.length -= length
            less.location += length
            let end = min(begin + length, NSMaxRange(lineRange))
            var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
            _ = CTLineGetTypographicBounds(line, &ascent, &descent, &leading)
            let startOffset = CTLineGetOffsetForStringIndex(line, begin, nil)
            var endOffset = CTLineGetOffsetForStringIndex(line, end, nil)
            if begin < end {
                var i = end - 1
                while endOffset == 0 && i > 0 {
                    endOffset = CTLineGetOffsetForStringIndex(line, i, nil)
                    i -= 1
                }
            }
            let origin = host.origins[index]
            rects.append(CGRect(x: origin.x + startOffset, y: origin.y - height + height * 0.12,
                                width: endOffset - startOffset, height: height + ceil(descent - leading)))
        }
        return rects
    }

    static func paragraphRange(_ string: NSAttributedString, at index: Int) -> NSRange {
        let text = string.string as NSString
        var blockRange = NSMakeRange(NSNotFound, 0)
        let block = string.attribute(TextInputAttributes.quote, at: index, effectiveRange: &blockRange) as? TextViewBlockQuoteData
        string.enumerateAttribute(TextInputAttributes.quote, in: NSRange(location: 0, length: string.length)) { value, range, _ in
            if value as? TextViewBlockQuoteData === block {
                blockRange.location = min(range.location, blockRange.location)
                blockRange.length += range.length
            }
        }
        var first = index, last = index
        var firstFound = false, lastFound = false
        if blockRange.location != NSNotFound, block != nil {
            first = blockRange.location - 1
            last = NSMaxRange(blockRange) + 1
            firstFound = true
            lastFound = true
        }
        while (first > 0 && !firstFound) || (last < string.length - 1 && !lastFound) {
            firstFound = text.substring(with: NSMakeRange(first, 1)) == "\n"
            lastFound = text.substring(with: NSMakeRange(last, 1)) == "\n"
            if first > 0, !firstFound { first -= 1 }
            if last < string.length - 1, !lastFound { last += 1 }
        }
        if lastFound { last = max(min(last, string.length - 1) - 1, 0) }
        if firstFound { first = min(first + 1, string.length - 1) }
        let location = max(0, min(first, string.length))
        return NSMakeRange(location, max(0, min(last + 1 - first, string.length - location)))
    }

    static func wordRange(_ attributed: NSAttributedString, at startIndex: Int) -> NSRange? {
        var prev = startIndex
        var next = startIndex
        var range = NSMakeRange(startIndex, 1)
        let string = attributed.string as NSString
        let char = string.substring(with: range) as NSString
        var effectiveRange = NSMakeRange(NSNotFound, 0)
        if attributed.attribute(.link, at: range.location, longestEffectiveRange: &effectiveRange, in: attributed.range) != nil, effectiveRange.location != NSNotFound {
            return effectiveRange
        }
        if char == "" { return nil }
        let tidyChar = char.trimmingCharacters(in: .alphanumerics)
        let valid = tidyChar == "" || tidyChar == "_" || tidyChar == "\u{FFFD}"
        var inBlockRange = NSMakeRange(0, 0)
        let inBlock = attributed.attribute(TextInputAttributes.quote, at: startIndex, effectiveRange: &inBlockRange) as? TextViewBlockQuoteData
        attributed.enumerateAttribute(TextInputAttributes.quote, in: NSRange(location: 0, length: attributed.length)) { value, blockRange, _ in
            if value as? TextViewBlockQuoteData === inBlock {
                inBlockRange = NSUnionRange(inBlockRange, blockRange)
            }
        }
        if inBlock != nil {
            range = inBlockRange
        } else {
            while valid {
                let prevBlock = attributed.attribute(.init("Attribute__Blockquote"), at: prev, effectiveRange: nil)
                let nextBlock = attributed.attribute(.init("Attribute__Blockquote"), at: next, effectiveRange: nil)
                let tidyPrev = string.substring(with: NSMakeRange(prev, 1)).trimmingCharacters(in: .alphanumerics)
                let tidyNext = string.substring(with: NSMakeRange(next, 1)).trimmingCharacters(in: .alphanumerics)
                var prevValid = (tidyPrev == "" || tidyPrev == "_" || tidyPrev == "\u{FFFD}") && prevBlock == nil
                var nextValid = (tidyNext == "" || tidyNext == "_" || tidyNext == "\u{FFFD}") && nextBlock == nil
                if prevValid && prev > 0 { prev -= 1 }
                if nextValid && next < string.length - 1 { next += 1 }
                range.location = prevValid ? prev : prev + 1
                range.length = next - range.location
                if prev == 0 { prevValid = false }
                if next == string.length - 1 {
                    nextValid = false
                    let nextTidy = string.substring(with: NSMakeRange(next, 1)).trimmingCharacters(in: .alphanumerics)
                    if nextTidy == "" || nextTidy == "_" || nextTidy == "\u{FFFD}" { range.length += 1 }
                }
                if !prevValid && !nextValid { break }
                if prev == 0 && !nextValid { break }
            }
        }
        return NSMakeRange(max(range.location, 0), min(max(range.length, 0), string.length))
    }
}

extension ChatHostSelectableText {
    enum Relink {
        case copies
        case rebuilds
        case unsupported
    }

    func prepareLinks() {
        guard relink == nil else { return }
        if host.lineFills.isEmpty, host.spoilerMaskBounds == nil, host.inlineMediaTint == nil, host.string.isEqual(to: attributedString.string) {
            relink = linkedLayout(paletteIdentity: host.paletteIdentity, links: []) == nil ? .unsupported : .copies
        } else {
            relink = .rebuilds
        }
    }

    private var inked: LoomHostTextLayout {
        let ink = glyphInk ?? host.measuredGlyphInk()
        glyphInk = ink
        return host.withGlyphInk(ink)
    }

    func hostLayout(paletteIdentity: Int, links: [(range: NSRange, target: String)]) -> LoomHostTextLayout? {
        let host = inked
        guard !links.isEmpty || host.paletteIdentity != paletteIdentity else { return host }
        guard !links.isEmpty else { return host.withPaletteIdentity(paletteIdentity) }
        prepareLinks()
        switch relink {
        case .copies: return host.withLinks(links, paletteIdentity: paletteIdentity)
        case .unsupported: return nil
        default: return linkedLayout(paletteIdentity: paletteIdentity, links: links)?.withGlyphInk(host.measuredGlyphInk())
        }
    }

    private func linkedLayout(paletteIdentity: Int, links: [(range: NSRange, target: String)]) -> LoomHostTextLayout? {
        LoomHostTextLayout(lines: host.lines, origins: host.origins, size: host.size, lineHeight: host.lineHeight, string: attributedString,
                           paletteIdentity: paletteIdentity, supported: host.supported, links: links, fills: host.fills,
                           backgroundFills: host.backgroundFills, vouchedKeys: ChatLoomTextBubble.AttributeKeys.vouched([.links, .entities, .richText]), spoilers: host.spoilers, spoilerColor: host.spoilerColor,
                           emojis: host.emojis, decoration: host.decoration)
    }
}

extension ChatLoomTextBubble {
    static func hostLayout(_ text: ChatDrawnSelectableText, drawingSize: CGSize, paletteIdentity: Int,
                           families: ChatLoomBubbleFamilies = [], links: [(range: NSRange, target: String)] = [],
                           fold: ChatLoomDrawnTextFold? = nil) -> LoomHostTextLayout? {
        if let legacy = text as? TextViewLayout {
            return hostLayout(legacy, drawingSize: drawingSize, paletteIdentity: paletteIdentity, families: families, links: links, fold: fold)
        }
        guard fold == nil, let hosted = text as? ChatHostSelectableText, hosted.host.size == drawingSize else { return nil }
        return hosted.hostLayout(paletteIdentity: paletteIdentity, links: links)
    }
}

extension ChatLoomDrawnHostText {
    static func runs(part: String, layout: ChatDrawnSelectableText, origin: CGPoint, fold: ChatLoomDrawnTextFold?) -> [ChatLoomDrawnTextRun] {
        guard let legacy = layout as? TextViewLayout else { return [] }
        return runs(part: part, layout: legacy, origin: origin, fold: fold, messageId: nil)
    }
}

extension ChatLoomDrawnSticker {
    static func bigEmojiLayout(_ layout: ChatDrawnSelectableText, drawingSize: CGSize, paletteIdentity: Int) -> LoomHostTextLayout? {
        guard let legacy = layout as? TextViewLayout else { return nil }
        return bigEmojiLayout(legacy, drawingSize: drawingSize, paletteIdentity: paletteIdentity)
    }
}
