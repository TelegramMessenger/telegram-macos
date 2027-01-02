import EditorTextGeometry
import Foundation; import LoomUI

@available(macOS 12, *)
extension DocumentEditor {
    var accessibilityTextMap: AccessibilityTextMap {
        return AccessibilityTextMap(regions: allLeafRegions().map { ($0.globalStart, $0.layout.attributedString.string) })
    }

    public var accessibility: LoomEditorAccessibility {
        let map = accessibilityTextMap
        return LoomEditorAccessibility(label: explicitAccessibilityLabel ?? RichTextEditorView.localize("RichTextEditor.Accessibility.Label", "Text Editor"),
                                       placeholder: placeholderDraws(forAccessibility: true).first?.text,
                                       value: map.text, selection: map.flatRange(forGlobal: selFrom, selTo),
                                       selectedText: text(inGlobalRange: selFrom, selTo),
                                       lines: map.lines)
    }

    public func setAccessibilityLabel(_ label: String?) { explicitAccessibilityLabel = label }

    public func accessibilitySelect(_ range: NSRange) {
        let map = accessibilityTextMap
        let lo = map.globalIndex(forFlat: range.location)
        let hi = map.globalIndex(forFlat: range.location + range.length)
        selectedGlobalRange = (lo, hi)
    }

    public func accessibilityRange(at point: NSPoint) -> NSRange {
        accessibilityTextMap.characterRange(forGlobal: closestGlobalPosition(to: point))
    }

    public func accessibilityRect(for range: NSRange) -> NSRect {
        let map = accessibilityTextMap
        let lo = map.globalIndex(forFlat: range.location)
        let hi = map.globalIndex(forFlat: range.location + range.length)
        let rects = selectionRects(globalFrom: lo, globalTo: hi)
        return rects.isEmpty ? caretRect(forGlobal: lo) : rects.dropFirst().reduce(rects[0]) { $0.union($1) }
    }
}
