import Colors; import EditorTextGeometry; import Foundation; import LoomCore; import LoomUI; import PlatformServices

@available(macOS 12, *)
final class BlockLayout {
    struct CachedSpoilerRun {
        let range: NSRange
        let rects: [CGRect]
    }

    struct CachedEmojiAttachment {
        let instanceID: String
        let id: String
        let renderBoost: CGFloat
        let rect: CGRect
    }

    let flow: PlatformTextFlow
    private(set) var contentVersion: UInt64 = 0
    private var cachedBoundingHeight: CGFloat?
    private var cachedHasSpoilers: Bool?
    private var cachedHasAttachments: Bool?
    private var cachedSpoilerRuns: (version: UInt64, width: CGFloat, runs: [CachedSpoilerRun])?
    private var cachedEmojiAttachments: (version: UInt64, width: CGFloat, items: [CachedEmojiAttachment])?

    init(attributedString: NSAttributedString, width: CGFloat) {
        guard let flow = Platform.textEditors?.makeFlow(attributedString, width: width) else { preconditionFailure("The rich editor needs a text flow") }
        self.flow = flow
        flow.onEdit = { [weak self] in self?.invalidateContent() }
    }

    private func invalidateContent() {
        cachedBoundingHeight = nil
        cachedHasSpoilers = nil
        cachedHasAttachments = nil
        cachedSpoilerRuns = nil
        cachedEmojiAttachments = nil
        contentVersion &+= 1
    }

    convenience init(text: String = "", attributes: [NSAttributedString.Key: Any] = [:], width: CGFloat) {
        self.init(attributedString: NSAttributedString(string: text, attributes: attributes), width: width)
    }

    func setText(_ text: String, attributes: [NSAttributedString.Key: Any]) {
        attributedString = NSAttributedString(string: text, attributes: attributes)
    }

    func setParagraphStyle(_ style: PlatformParagraph, forceBold: Bool = false, always: Bool = false) {
        let restyled = NSMutableAttributedString(attributedString: attributedString)
        let full = NSRange(location: 0, length: restyled.length)
        restyled.addAttribute(.paragraphStyle, value: style.attribute, range: full)
        if forceBold {
            restyled.enumerateAttribute(.font, in: full, options: []) { value, range, _ in
                guard let font = LoomFont.attribute(value), !font.isBold else { return }
                restyled.addAttribute(.font, value: font.styled(bold: true), range: range)
            }
        }
        if always || !attributedString.isEqual(to: restyled) { attributedString = restyled }
    }

    func setText(_ text: String, attributes: [NSAttributedString.Key: Any], foreground: [(range: NSRange, color: PlatformColor)]) -> Bool {
        let colored = NSMutableAttributedString(string: text, attributes: attributes)
        for run in foreground {
            colored.addAttribute(.foregroundColor, value: run.color.ink, range: run.range)
        }
        guard !colored.isEqual(to: attributedString) else { return false }
        attributedString = colored
        return true
    }

    var attributedString: NSAttributedString {
        get { flow.text }
        set {
            clearSpoilerRendering()
            flow.text.setAttributedString(newValue)
            invalidateContent()
        }
    }

    var hasSpoilers: Bool {
        if let cachedHasSpoilers { return cachedHasSpoilers }
        let found = containsAttribute(.rtSpoiler) { ($0 as? Bool) == true }
        cachedHasSpoilers = found
        return found
    }

    var hasAttachments: Bool {
        if let cachedHasAttachments { return cachedHasAttachments }
        let found = containsAttribute(.attachment) { $0 != nil }
        cachedHasAttachments = found
        return found
    }

    private func containsAttribute(_ key: NSAttributedString.Key, where matches: (Any?) -> Bool) -> Bool {
        let text = attributedString
        return !text.allAttributeValues(key, in: NSRange(location: 0, length: text.length)) { !matches($0) }
    }

    private var hiddenRanges: [NSRange] = []

    private func clearSpoilerRendering() { setSpoilerHidden([]) }

    @discardableResult
    func setSpoilerHidden(_ ranges: [NSRange]) -> Bool {
        let effective = ranges.filter { $0.length > 0 }
        if effective == hiddenRanges { return false }
        flow.hide(effective)
        hiddenRanges = effective
        return true
    }

    var length: Int { flow.text.length }

    var hasSpoilerHidden: Bool { !hiddenRanges.isEmpty }

    func spoilerRuns() -> [CachedSpoilerRun] {
        guard hasSpoilers else { return [] }
        let width = flow.width
        if let cached = cachedSpoilerRuns, cached.version == contentVersion, cached.width == width {
            return cached.runs
        }
        let attr = attributedString
        var runs: [CachedSpoilerRun] = []
        attr.enumerateAttribute(.rtSpoiler, in: NSRange(location: 0, length: attr.length), options: []) { value, range, _ in
            guard (value as? Bool) == true else { return }
            runs.append(CachedSpoilerRun(range: range, rects: selectionRects(start: range.location, end: NSMaxRange(range))))
        }
        cachedSpoilerRuns = (contentVersion, width, runs)
        return runs
    }

    func emojiAttachments() -> [CachedEmojiAttachment] {
        guard hasAttachments else { return [] }
        let width = flow.width
        if let cached = cachedEmojiAttachments, cached.version == contentVersion, cached.width == width {
            return cached.items
        }
        let attr = attributedString
        var items: [CachedEmojiAttachment] = []
        attr.enumerateAttribute(.attachment, in: NSRange(location: 0, length: attr.length), options: []) { value, range, _ in
            guard let att = EmojiTextAttachment.attribute(value),
                  let box = selectionRects(start: range.location, end: range.location + range.length).first else { return }
            items.append(CachedEmojiAttachment(instanceID: att.ref.instanceID, id: att.ref.id, renderBoost: att.renderBoost, rect: box))
        }
        cachedEmojiAttachments = (contentVersion, width, items)
        return items
    }

    func setWidth(_ width: CGFloat) {
        guard abs(flow.width - width) > 0.01 else { return }
        flow.width = width
        cachedBoundingHeight = nil
        cachedSpoilerRuns = nil
        cachedEmojiAttachments = nil
    }

    var boundingHeight: CGFloat {
        if let cached = cachedBoundingHeight { return cached }
        let height = flow.height
        cachedBoundingHeight = height
        return height
    }

    var firstLineBaselineFromTop: CGFloat? {
        var result: CGFloat?
        flow.visitLines { line in
            result = line.origin.y + line.baseline
            return false
        }
        return result
    }

    func caretRect(atOffset offset: Int) -> CGRect {
        guard let frame = flow.segments(in: NSRange(location: offset, length: 0)).first else { return CGRect(x: 0, y: 0, width: 2, height: 20) }
        return CGRect(x: frame.minX, y: frame.minY, width: 2, height: max(frame.height, 20))
    }

    func visualLineBoundary(atOffset offset: Int, forward: Bool) -> Int {
        let total = length
        guard total > 0 else { return 0 }
        let clamped = max(0, min(offset, total))
        var search = EditorLineBoundary(offset: clamped, textLength: total, forward: forward, caret: caretRect(atOffset: clamped))
        flow.visitLines { search.visit(EditorTextLine($0, textLength: total)) }
        return search.resolve(caretAt: caretRect(atOffset:))
    }

    func selectionRects(start: Int, end: Int) -> [CGRect] {
        start < end ? flow.segments(in: NSRange(location: start, length: end - start)) : []
    }

    var maxSelectionWidth: CGFloat {
        selectionRects(start: 0, end: length).lazy.map(\.width).max() ?? 0
    }

    func closestOffset(toPoint point: CGPoint) -> Int {
        let total = length
        if total == 0 { return 0 }
        var search = EditorClosestOffset<PlatformTextFlowLine>(to: point)
        flow.visitLines { line in
            search.visit(EditorTextLine(line, textLength: total), line)
            return true
        }
        return search.resolve(index: { line in
            let index = line.index(CGPoint(x: point.x - line.origin.x - line.bounds.minX, y: line.bounds.height * 0.5))
            return index == NSNotFound ? nil : line.paragraphStart + index
        }, caretAt: caretRect(atOffset:))
    }

    func textPaint(at origin: CGPoint) -> LoomContextPaint {
        flow.paint(at: origin) as? LoomContextPaint ?? .group([])
    }

    func replace(start: Int, end: Int, with string: NSAttributedString) {
        clearSpoilerRendering()
        flow.text.replaceCharacters(in: NSRange(location: start, length: end - start), with: string)
        flow.invalidate()
    }

    func replace(start: Int, end: Int, text: String = "", attributes: [NSAttributedString.Key: Any] = [:]) {
        replace(start: start, end: end, with: NSAttributedString(string: text, attributes: attributes))
    }
}

extension NSAttributedString {
    func allAttributeValues(_ key: Key, in range: NSRange, satisfy: (Any?) -> Bool) -> Bool {
        var offset = range.location
        let end = NSMaxRange(range)
        while offset < end {
            var run = NSRange()
            let value = attribute(key, at: offset, longestEffectiveRange: &run, in: range)
            if !satisfy(value) { return false }
            offset = NSMaxRange(run)
        }
        return true
    }
}

private extension EditorTextLine {
    init(_ line: PlatformTextFlowLine, textLength: Int) {
        self.init(location: line.paragraphStart + line.range.location, length: line.range.length, textLength: textLength,
                  minY: line.origin.y + line.bounds.minY, maxY: line.origin.y + line.bounds.maxY)
    }
}
