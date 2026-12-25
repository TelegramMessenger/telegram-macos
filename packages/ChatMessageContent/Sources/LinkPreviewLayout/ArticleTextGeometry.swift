import Foundation
import LoomUI
import PlatformServices

public enum ArticleTextGeometry {
    public static func linkSpan(_ link: NSRange, in line: some PlatformTextLine, start: Int, width: CGFloat, text: NSString, continues: Bool,
                                isRightToLeft: Bool) -> (x: CGFloat, width: CGFloat) {
        func edge(_ index: Int) -> CGFloat {
            let offset = line.offset(at: index)
            guard index > start else { return offset }
            let previous = text.rangeOfComposedCharacterSequence(at: index - 1).location
            return (offset + line.offset(at: previous)) / 2
        }
        let a = edge(link.location), b = continues && !isRightToLeft ? width : edge(NSMaxRange(link))
        return (min(a, b), abs(b - a))
    }

    public static func word(at index: Int, in text: NSString) -> NSRange? {
        func isWord(_ i: Int) -> Bool {
            guard i >= 0, i < text.length else { return false }
            let tidy = text.substring(with: NSRange(location: i, length: 1)).trimmingCharacters(in: .alphanumerics)
            return tidy.isEmpty || tidy == "_" || tidy == "\u{FFFD}"
        }
        guard isWord(index) else { return nil }
        var lower = index, upper = index
        while isWord(lower - 1) { lower -= 1 }
        while isWord(upper + 1) { upper += 1 }
        return NSRange(location: lower, length: upper - lower + 1)
    }

    public static func selection(_ range: NSRange, in line: some PlatformTextLine, lineRange: NSRange, frame: CGRect) -> CGRect {
        let part = NSIntersectionRange(lineRange, range)
        guard part.length > 0 else { return .zero }
        let start = line.offset(at: part.location)
        let end = line.offset(at: NSMaxRange(part))
        return CGRect(x: frame.minX + start, y: frame.minY - 2, width: end - start, height: frame.height + 6)
    }
}
