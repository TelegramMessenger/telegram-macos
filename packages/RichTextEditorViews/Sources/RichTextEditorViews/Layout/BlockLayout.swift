import AppKit
import EditorTextGeometry
import LoomUI

@available(macOS 12, *)
final class BlockLayout: NSObject, NSTextStorageDelegate {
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

    let contentStorage: NSTextContentStorage
    let layoutManager: NSTextLayoutManager
    let container: NSTextContainer
    private(set) var contentVersion: UInt64 = 0
    private var cachedBoundingHeight: CGFloat?
    private var cachedHasSpoilers: Bool?
    private var cachedHasAttachments: Bool?
    private var cachedSpoilerRuns: (version: UInt64, width: CGFloat, runs: [CachedSpoilerRun])?
    private var cachedEmojiAttachments: (version: UInt64, width: CGFloat, items: [CachedEmojiAttachment])?

    init(attributedString: NSAttributedString, width: CGFloat) {
        contentStorage = NSTextContentStorage()
        layoutManager = NSTextLayoutManager()
        container = NSTextContainer(size: CGSize(width: width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        layoutManager.textContainer = container
        contentStorage.addTextLayoutManager(layoutManager)
        let storage = NSTextStorage(attributedString: attributedString)
        super.init()
        storage.delegate = self
        contentStorage.textStorage = storage
    }

    func textStorage(_ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorageEditActions, range editedRange: NSRange, changeInLength delta: Int) {
        invalidateContent()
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

    func setParagraphStyle(_ style: NSParagraphStyle, forceBold: Bool = false, always: Bool = false) {
        let restyled = NSMutableAttributedString(attributedString: attributedString)
        let full = NSRange(location: 0, length: restyled.length)
        restyled.addAttribute(.paragraphStyle, value: style, range: full)
        if forceBold {
            restyled.enumerateAttribute(.font, in: full, options: []) { value, range, _ in
                guard let font = value as? NSFont,
                      !font.fontDescriptor.symbolicTraits.contains(.bold) else { return }
                if let bold = font.settingEditorTrait(.bold, enabled: true) {
                    restyled.addAttribute(.font, value: bold, range: range)
                }
            }
        }
        if always || !attributedString.isEqual(to: restyled) { attributedString = restyled }
    }

    func setText(_ text: String, attributes: [NSAttributedString.Key: Any], foreground: [(range: NSRange, color: NSColor)]) -> Bool {
        let colored = NSMutableAttributedString(string: text, attributes: attributes)
        for run in foreground {
            colored.addAttribute(.foregroundColor, value: run.color, range: run.range)
        }
        guard !colored.isEqual(to: attributedString) else { return false }
        attributedString = colored
        return true
    }

    var editableText: NSMutableAttributedString? { contentStorage.textStorage }

    var attributedString: NSAttributedString {
        get { editableText ?? NSAttributedString() }
        set {
            clearSpoilerRendering()
            contentStorage.textStorage?.setAttributedString(newValue)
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

    private var spoilerTextRanges: [NSTextRange] = []
    private var spoilerLocalRanges: [NSRange] = []

    private func clearSpoilerRendering() {
        removeSpoilerRendering()
        spoilerLocalRanges = []
    }

    private func removeSpoilerRendering() {
        for range in spoilerTextRanges { layoutManager.removeRenderingAttribute(.foregroundColor, for: range) }
        spoilerTextRanges.removeAll()
    }

    @discardableResult
    func setSpoilerHidden(_ ranges: [NSRange]) -> Bool {
        let effective = ranges.filter { $0.length > 0 }
        if effective == spoilerLocalRanges { return false }
        removeSpoilerRendering()
        for r in effective {
            guard let tr = textRange(r.location, r.location + r.length) else { continue }
            layoutManager.addRenderingAttribute(.foregroundColor, value: NSColor.clear, for: tr)
            spoilerTextRanges.append(tr)
        }
        spoilerLocalRanges = effective
        return true
    }

    var length: Int { contentStorage.textStorage?.length ?? 0 }

    var hasSpoilerHidden: Bool { !spoilerLocalRanges.isEmpty }

    func spoilerRuns() -> [CachedSpoilerRun] {
        guard hasSpoilers else { return [] }
        let width = container.size.width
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
        let width = container.size.width
        if let cached = cachedEmojiAttachments, cached.version == contentVersion, cached.width == width {
            return cached.items
        }
        let attr = attributedString
        var items: [CachedEmojiAttachment] = []
        attr.enumerateAttribute(.attachment, in: NSRange(location: 0, length: attr.length), options: []) { value, range, _ in
            guard let att = value as? EmojiTextAttachment,
                  let box = selectionRects(start: range.location, end: range.location + range.length).first else { return }
            items.append(CachedEmojiAttachment(instanceID: att.ref.instanceID, id: att.ref.id, renderBoost: att.renderBoost, rect: box))
        }
        cachedEmojiAttachments = (contentVersion, width, items)
        return items
    }

    func setWidth(_ width: CGFloat) {
        guard abs(container.size.width - width) > 0.01 else { return }
        container.size = CGSize(width: width, height: .greatestFiniteMagnitude)
        cachedBoundingHeight = nil
        cachedSpoilerRuns = nil
        cachedEmojiAttachments = nil
    }

    var boundingHeight: CGFloat {
        if let cached = cachedBoundingHeight { return cached }
        var maxY: CGFloat = 0
        layoutManager.enumerateTextLayoutFragments(from: nil, options: [.ensuresLayout]) { fragment in
            maxY = max(maxY, fragment.layoutFragmentFrame.maxY)
            return true
        }
        cachedBoundingHeight = maxY
        return maxY
    }

    var firstLineBaselineFromTop: CGFloat? {
        var result: CGFloat?
        layoutManager.enumerateTextLayoutFragments(from: nil, options: [.ensuresLayout]) { fragment in
            guard let line = fragment.textLineFragments.first else { return true }
            result = fragment.layoutFragmentFrame.minY + line.glyphOrigin.y
            return false
        }
        return result
    }

    func textRange(_ start: Int, _ end: Int) -> NSTextRange? {
        let docStart = contentStorage.documentRange.location
        guard let s = contentStorage.location(docStart, offsetBy: start),
              let e = contentStorage.location(docStart, offsetBy: end) else { return nil }
        return NSTextRange(location: s, end: e)
    }

    func caretRect(atOffset offset: Int) -> CGRect {
        guard let range = textRange(offset, offset) else { return CGRect(x: 0, y: 0, width: 2, height: 20) }
        var rect = CGRect(x: 0, y: 0, width: 2, height: 20)
        layoutManager.enumerateTextSegments(in: range, type: .selection, options: []) { _, frame, _, _ in
            rect = CGRect(x: frame.minX, y: frame.minY, width: 2, height: max(frame.height, 20))
            return false
        }
        return rect
    }

    func visualLineBoundary(atOffset offset: Int, forward: Bool) -> Int {
        let total = length
        guard total > 0 else { return 0 }
        let clamped = max(0, min(offset, total))
        var search = EditorLineBoundary(offset: clamped, textLength: total, forward: forward, caret: caretRect(atOffset: clamped))
        enumerateLines { line, _, _, _ in search.visit(line) }
        return search.resolve(caretAt: caretRect(atOffset:))
    }

    private func enumerateLines(_ body: (EditorTextLine, NSTextLineFragment, CGPoint, Int) -> Bool) {
        let total = length
        let documentStart = contentStorage.documentRange.location
        layoutManager.enumerateTextLayoutFragments(from: nil, options: [.ensuresLayout]) { fragment in
            let fragmentStart = contentStorage.offset(from: documentStart, to: fragment.rangeInElement.location)
            let origin = fragment.layoutFragmentFrame.origin
            for line in fragment.textLineFragments {
                let range = line.characterRange
                let bounds = line.typographicBounds
                let box = EditorTextLine(location: fragmentStart + range.location, length: range.length, textLength: total,
                                         minY: origin.y + bounds.minY, maxY: origin.y + bounds.maxY)
                if !body(box, line, origin, fragmentStart) { return false }
            }
            return true
        }
    }

    func selectionRects(start: Int, end: Int) -> [CGRect] {
        guard start < end, let range = textRange(start, end) else { return [] }
        var rects: [CGRect] = []
        layoutManager.enumerateTextSegments(in: range, type: .selection, options: []) { _, frame, _, _ in
            rects.append(frame)
            return true
        }
        return rects
    }

    var maxSelectionWidth: CGFloat {
        selectionRects(start: 0, end: length).lazy.map(\.width).max() ?? 0
    }

    func closestOffset(toPoint point: CGPoint) -> Int {
        guard length > 0 else { return 0 }
        var search = EditorClosestOffset<(line: NSTextLineFragment, origin: CGPoint, start: Int)>(to: point)
        enumerateLines { line, fragment, origin, start in
            search.visit(line, (fragment, origin, start))
            return true
        }
        return search.resolve(index: { fragment in
            let bounds = fragment.line.typographicBounds
            let local = CGPoint(x: point.x - fragment.origin.x - bounds.minX, y: bounds.height * 0.5)
            let index = fragment.line.characterIndex(for: local)
            return index == NSNotFound ? nil : fragment.start + index
        }, caretAt: caretRect(atOffset:))
    }

    func textPaint(at origin: CGPoint) -> LoomContextPaint {
        .text(LoomContextText(layoutManager, at: origin))
    }

    func replace(start: Int, end: Int, with string: NSAttributedString) {
        clearSpoilerRendering()
        contentStorage.textStorage?.replaceCharacters(in: NSRange(location: start, length: end - start),
                                                       with: string)
        layoutManager.invalidateLayout(for: layoutManager.documentRange)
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
