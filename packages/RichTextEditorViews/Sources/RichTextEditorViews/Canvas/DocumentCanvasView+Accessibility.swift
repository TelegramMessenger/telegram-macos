import Colors; import EditorTextGeometry; import Foundation; import LoomCore; import LoomUI; import PlatformServices

@available(macOS 12, *)
extension DocumentCanvasSession {
    var accessibilityTextMap: AccessibilityTextMap {
        return AccessibilityTextMap(regions: allLeafRegions().map { ($0.globalStart, $0.layout.attributedString.string) })
    }

    var accessibility: LoomEditorAccessibility {
        let map = accessibilityTextMap
        return LoomEditorAccessibility(label: explicitAccessibilityLabel ?? editorLocalized("RichTextEditor.Accessibility.Label", "Text Editor"),
                                       placeholder: placeholderDraws(forAccessibility: true).first?.text,
                                       value: map.text, selection: map.flatRange(forGlobal: selFrom, selTo),
                                       selectedText: text(inGlobalRange: selFrom, selTo),
                                       lines: map.lines)
    }

    func setAccessibilityLabel(_ label: String?) { explicitAccessibilityLabel = label }

    func accessibilitySelect(_ range: NSRange) {
        let map = accessibilityTextMap
        let lo = map.globalIndex(forFlat: range.location)
        let hi = map.globalIndex(forFlat: range.location + range.length)
        selectedGlobalRange = (lo, hi)
    }

    func accessibilityRange(at point: NSPoint) -> NSRange {
        accessibilityTextMap.characterRange(forGlobal: closestGlobalPosition(to: point))
    }

    func accessibilityRect(for range: NSRange) -> NSRect {
        let map = accessibilityTextMap
        let lo = map.globalIndex(forFlat: range.location)
        let hi = map.globalIndex(forFlat: range.location + range.length)
        let rects = selectionRects(globalFrom: lo, globalTo: hi)
        return rects.isEmpty ? caretRect(forGlobal: lo) : rects.dropFirst().reduce(rects[0]) { $0.union($1) }
    }

    func postAccessibilitySelectionChanged() {
        Platform.current.accessibility.textChanged(in: view, selection: true)
    }

    func postAccessibilityValueChanged() {
        Platform.current.accessibility.textChanged(in: view, selection: false)
    }
}
