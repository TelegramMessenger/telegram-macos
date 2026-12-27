import Foundation
import RichTextEditorCore

@available(macOS 12, *)
struct LeafTextRegion {
    let layout: BlockLayout
    let globalStart: Int
    let length: Int
    let ref: TextNodeRef
    let canvasOrigin: CGPoint

    func localRange(from: Int, to: Int) -> Range<Int>? {
        let lower = max(globalStart, from)
        let upper = min(globalStart + length, to)
        guard lower < upper else { return nil }
        return (lower - globalStart)..<(upper - globalStart)
    }

    func text(in localRange: Range<Int>) -> String {
        (layout.attributedString.string as NSString).substring(with: NSRange(localRange))
    }

    func line(at local: Int) -> (start: Int, end: Int, next: Int) {
        let text = layout.attributedString.string as NSString
        let range = text.paragraphRange(for: NSRange(location: min(local, text.length), length: 0)), next = NSMaxRange(range)
        return (range.location, text.substring(with: range).hasSuffix("\n") ? next - 1 : next, next)
    }

    func characterRange(at globalOffset: Int) -> NSRange {
        let text = layout.attributedString.string as NSString
        let range = text.rangeOfComposedCharacterSequence(at: globalOffset - globalStart)
        return NSRange(location: globalStart + range.location, length: range.length)
    }
}
