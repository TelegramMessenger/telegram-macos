#if canImport(AppKit)
import AppKit
import RichTextEditorCore

struct AccessibilityTextMap {
    struct Segment {
        let globalStart: Int
        let length: Int
        let flatStart: Int
    }

    let text: String
    let segments: [Segment]

    init(regions: [(globalStart: Int, string: String)]) {
        var text = ""
        var segments: [Segment] = []
        var flat = 0
        for (index, region) in regions.enumerated() {
            if index > 0 {
                text += "\n"
                flat += 1
            }
            let length = (region.string as NSString).length
            segments.append(Segment(globalStart: region.globalStart, length: length, flatStart: flat))
            text += region.string
            flat += length
        }
        self.text = text
        self.segments = segments
    }

    var length: Int {
        return (text as NSString).length
    }

    func flatIndex(forGlobal global: Int) -> Int {
        for segment in segments {
            if global < segment.globalStart {
                return segment.flatStart
            }
            if global <= segment.globalStart + segment.length {
                return segment.flatStart + (global - segment.globalStart)
            }
        }
        return length
    }

    func globalIndex(forFlat flat: Int) -> Int {
        for segment in segments {
            if flat <= segment.flatStart + segment.length {
                return segment.globalStart + max(0, flat - segment.flatStart)
            }
        }
        if let last = segments.last {
            return last.globalStart + last.length
        }
        return 0
    }

    func flatRange(forGlobal from: Int, _ to: Int) -> NSRange {
        let lo = flatIndex(forGlobal: min(from, to))
        let hi = flatIndex(forGlobal: max(from, to))
        return NSRange(location: lo, length: max(0, hi - lo))
    }

    func line(forFlat index: Int) -> Int {
        var line = 0
        for (i, segment) in segments.enumerated() where i > 0 {
            if index >= segment.flatStart {
                line = i
            }
        }
        return line
    }

    func flatRange(forLine line: Int) -> NSRange {
        guard line >= 0, line < segments.count else {
            return NSRange(location: NSNotFound, length: 0)
        }
        let segment = segments[line]
        return NSRange(location: segment.flatStart, length: segment.length)
    }
}

@available(macOS 12, *)
extension DocumentCanvasView {
    var accessibilityTextMap: AccessibilityTextMap {
        return AccessibilityTextMap(regions: allLeafRegions().map { ($0.globalStart, $0.layout.attributedString.string) })
    }

    override func accessibilityParent() -> Any? {
        guard window != nil, let superview else {
            return nil
        }
        if let resolved = accessibilityParentResolver?() {
            return resolved
        }
        return NSAccessibility.unignoredAncestor(of: superview)
    }

    override func isAccessibilityElement() -> Bool {
        return true
    }

    override func accessibilityIsIgnored() -> Bool {
        return false
    }

    override func accessibilityRole() -> NSAccessibility.Role? {
        return .textArea
    }

    override func accessibilityLabel() -> String? {
        return explicitAccessibilityLabel ?? editorLocalized("RichTextEditor.Accessibility.Label", "Text Editor")
    }

    override func setAccessibilityLabel(_ accessibilityLabel: String?) {
        explicitAccessibilityLabel = accessibilityLabel
    }

    override func accessibilityPlaceholderValue() -> String? {
        return placeholderDraws().first?.text
    }

    override func accessibilityValue() -> Any? {
        return accessibilityTextMap.text
    }

    override func isAccessibilityFocused() -> Bool {
        return window?.firstResponder === self
    }

    override func setAccessibilityFocused(_ accessibilityFocused: Bool) {
        if accessibilityFocused {
            window?.makeFirstResponder(self)
        }
    }

    override func accessibilityNumberOfCharacters() -> Int {
        return accessibilityTextMap.length
    }

    override func accessibilitySelectedTextRange() -> NSRange {
        return accessibilityTextMap.flatRange(forGlobal: selFrom, selTo)
    }

    override func setAccessibilitySelectedTextRange(_ range: NSRange) {
        let map = accessibilityTextMap
        let lo = map.globalIndex(forFlat: range.location)
        let hi = map.globalIndex(forFlat: range.location + range.length)
        selectedGlobalRange = (lo, hi)
    }

    override func accessibilitySelectedText() -> String? {
        return text(inGlobalRange: selFrom, selTo)
    }

    override func accessibilityVisibleCharacterRange() -> NSRange {
        return NSRange(location: 0, length: accessibilityTextMap.length)
    }

    override func accessibilityInsertionPointLineNumber() -> Int {
        let map = accessibilityTextMap
        return map.line(forFlat: map.flatIndex(forGlobal: head))
    }

    override func accessibilityLine(for index: Int) -> Int {
        return accessibilityTextMap.line(forFlat: index)
    }

    override func accessibilityRange(forLine line: Int) -> NSRange {
        return accessibilityTextMap.flatRange(forLine: line)
    }

    override func accessibilityString(for range: NSRange) -> String? {
        let text = accessibilityTextMap.text as NSString
        guard range.location != NSNotFound, NSMaxRange(range) <= text.length else {
            return nil
        }
        return text.substring(with: range)
    }

    override func accessibilityAttributedString(for range: NSRange) -> NSAttributedString? {
        return accessibilityString(for: range).map { NSAttributedString(string: $0) }
    }

    override func accessibilityRange(for index: Int) -> NSRange {
        let text = accessibilityTextMap.text as NSString
        guard index >= 0, index < text.length else {
            return NSRange(location: NSNotFound, length: 0)
        }
        return text.rangeOfComposedCharacterSequence(at: index)
    }

    override func accessibilityRange(for point: NSPoint) -> NSRange {
        guard let window else {
            return NSRange(location: NSNotFound, length: 0)
        }
        let viewPoint = convert(window.convertPoint(fromScreen: point), from: nil)
        let map = accessibilityTextMap
        let index = map.flatIndex(forGlobal: closestGlobalPosition(to: viewPoint))
        return NSRange(location: index, length: index < map.length ? 1 : 0)
    }

    override func accessibilityFrame(for range: NSRange) -> NSRect {
        guard let window else {
            return .zero
        }
        let map = accessibilityTextMap
        let lo = map.globalIndex(forFlat: range.location)
        let hi = map.globalIndex(forFlat: range.location + range.length)
        let rects = selectionRects(globalFrom: lo, globalTo: hi)
        let rect = rects.isEmpty ? caretRect(forGlobal: lo) : rects.dropFirst().reduce(rects[0]) { $0.union($1) }
        return window.convertToScreen(convert(rect, to: nil))
    }

    func postAccessibilitySelectionChanged() {
        NSAccessibility.post(element: self, notification: .selectedTextChanged)
    }

    func postAccessibilityValueChanged() {
        NSAccessibility.post(element: self, notification: .valueChanged)
    }
}
#endif
