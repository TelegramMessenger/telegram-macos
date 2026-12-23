import Colors; import Foundation; import LoomCore; import LoomUI; import PlatformServices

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

    func flatRange(forLine line: Int) -> NSRange {
        guard line >= 0, line < segments.count else {
            return NSRange(location: NSNotFound, length: 0)
        }
        let segment = segments[line]
        return NSRange(location: segment.flatStart, length: segment.length)
    }
}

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
                                       lines: map.segments.indices.map(map.flatRange(forLine:)))
    }

    func setAccessibilityLabel(_ label: String?) { explicitAccessibilityLabel = label }

    func accessibilitySelect(_ range: NSRange) {
        let map = accessibilityTextMap
        let lo = map.globalIndex(forFlat: range.location)
        let hi = map.globalIndex(forFlat: range.location + range.length)
        selectedGlobalRange = (lo, hi)
    }

    func accessibilityRange(at point: NSPoint) -> NSRange {
        let map = accessibilityTextMap
        let index = map.flatIndex(forGlobal: closestGlobalPosition(to: point))
        return NSRange(location: index, length: index < map.length ? 1 : 0)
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
