import Foundation

package struct AccessibilityTextMap {
    package let text: String
    private let segments: [(start: Int, line: NSRange)]
    package var lines: [NSRange] { segments.map { $0.line } }

    package init(regions: [(globalStart: Int, string: String)]) {
        text = regions.map { $0.string }.joined(separator: "\n")
        var offset = 0
        segments = regions.map { region in
            let line = NSRange(location: offset, length: region.string.utf16.count)
            offset = NSMaxRange(line) + 1
            return (region.globalStart, line)
        }
    }

    private func flatIndex(forGlobal global: Int) -> Int {
        for (start, line) in segments {
            if global < start { return line.location }
            if global <= start + line.length { return line.location + (global - start) }
        }
        return text.utf16.count
    }

    package func globalIndex(forFlat flat: Int) -> Int {
        for (start, line) in segments where flat <= NSMaxRange(line) {
            return flat < line.location ? start : start + (flat - line.location)
        }
        return segments.last.map { $0.start + $0.line.length } ?? 0
    }

    package func flatRange(forGlobal from: Int, _ to: Int) -> NSRange {
        let start = flatIndex(forGlobal: min(from, to))
        return NSRange(location: start, length: flatIndex(forGlobal: max(from, to)) - start)
    }

    package func characterRange(forGlobal global: Int) -> NSRange {
        let index = flatIndex(forGlobal: global)
        let string = text as NSString
        return index < string.length ? string.rangeOfComposedCharacterSequence(at: index) : NSRange(location: index, length: 0)
    }
}
