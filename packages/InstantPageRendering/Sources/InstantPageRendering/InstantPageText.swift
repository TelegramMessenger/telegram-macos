import Colors; import Foundation
import ChatInputText
import LoomCore; import LoomUI
#if canImport(PlatformTextMac)
import PlatformTextMac
#endif

public struct InstantPageSpan {
    var face: LoomCoreTextBackend.Label.Span
    var spacing: CGFloat?
    var marker: PlatformColor?
    var anchor: InstantPageTextAnchorItem?
    var image: (id: Int64, size: CGSize)?
    var formula: InstantPageMathAttachment?
    var button: InstantPageInlineButtonAttachment?
    var spoiler = false
    var strike = false
    public internal(set) var url: InstantPageUrlItem?
    public internal(set) var emoji: TextInputTextCustomEmojiAttribute?
    public fileprivate(set) var range = NSRange()

    public var font: LoomFont? { face.font }
    public var color: PlatformColor? { face.color.map { PlatformColor($0) } }
}

public struct InstantPageText {
    public private(set) var spans: [InstantPageSpan] = []
    public private(set) var string = ""
    public private(set) var length = 0

    init() {}

    init(_ span: InstantPageSpan) {
        append(span)
    }

    mutating func append(_ source: InstantPageSpan) {
        guard !source.face.text.isEmpty else { return }
        var span = source
        span.range = NSRange(location: length, length: span.face.text.utf16.count)
        span.face.identity = spans.count
        spans.append(span)
        string.append(span.face.text)
        length += span.range.length
    }

    mutating func append(_ other: Self) {
        for span in other.spans { append(span) }
    }

    mutating func update(_ transform: (inout InstantPageSpan) -> Void) {
        for index in spans.indices { transform(&spans[index]) }
    }

    public var label: LoomCoreTextBackend.Label {
        .init(spans: spans.map(\.face), color: nil)
    }

    public func buttonLabel(color: PlatformColor? = nil) -> LoomCoreTextBackend.Label {
        .init(spans: spans.map { span in
            var face = span.face
            face.inkFromContext = color == nil && span.emoji == nil
            face.color = span.emoji == nil ? color?.cgColor : PlatformColor.clear.cgColor
            return face
        }, color: nil)
    }

    private func firstIndex(at offset: Int) -> Int {
        var lower = 0
        var upper = spans.count
        while lower < upper {
            let mid = (lower + upper) / 2
            if NSMaxRange(spans[mid].range) <= offset { lower = mid + 1 } else { upper = mid }
        }
        return lower
    }

    public func span(at offset: Int) -> InstantPageSpan? {
        guard offset >= 0, offset < length else { return nil }
        return spans[firstIndex(at: offset)]
    }

    func forEachSpan(in range: NSRange, _ body: (InstantPageSpan, NSRange) -> Void) {
        guard range.location >= 0, range.location < length, range.length > 0 else { return }
        var index = firstIndex(at: range.location)
        while index < spans.count && spans[index].range.location < NSMaxRange(range) {
            let span = spans[index]
            body(span, NSIntersectionRange(span.range, range))
            index += 1
        }
    }

    private func groups<T: Equatable>(in range: NSRange, value: (InstantPageSpan) -> T?, body: (T, NSRange) -> Void) {
        var pending: (T, NSRange)?
        forEachSpan(in: range) { span, part in
            let next = value(span)
            if let (current, previous) = pending {
                if current == next {
                    pending = (current, NSUnionRange(previous, part))
                    return
                }
                body(current, previous)
            }
            pending = next.map { ($0, part) }
        }
        if let pending { body(pending.0, pending.1) }
    }

    public func links(in range: NSRange, _ body: (InstantPageUrlItem, NSRange) -> Void) {
        groups(in: range, value: { $0.url }, body: body)
    }

    public func strikes(_ body: (NSRange) -> Void) {
        groups(in: NSRange(location: 0, length: length), value: { $0.strike ? true : nil }) { _, range in body(range) }
    }

    func spoilers(in range: NSRange, _ body: (NSRange) -> Void) {
        groups(in: range, value: { $0.spoiler ? true : nil }) { _, range in body(range) }
    }

    func highlighting(_ highlight: CodeSyntax.Highlight) -> Self? {
        let source = string as NSString
        var result = Self()
        var start = 0
        func append(until end: Int, color: PlatformColor? = nil) {
            forEachSpan(in: NSRange(start..<end)) { span, part in
                var copy = span
                if let color { copy.face.color = color.cgColor }
                if part != span.range { copy.face.text = source.substring(with: part) }
                result.append(copy)
            }
            start = end
        }
        guard CodeSyntax.apply(highlight, to: string, offset: 0, { range, color in
            append(until: range.location)
            append(until: NSMaxRange(range), color: color)
        }) else { return nil }
        append(until: length)
        return result
    }

    func slice(_ range: NSRange) -> Self {
        var result = Self()
        let source = string as NSString
        forEachSpan(in: range) { span, part in
            var copy = span
            if part != span.range { copy.face.text = source.substring(with: part) }
            result.append(copy)
        }
        return result
    }
}

extension LoomTypesetter.Breaker {
    func lineBreak(from start: Int, width: CGFloat) -> Int { suggestedCount(at: start, width: width) }
    func clusterBreak(from start: Int, width: CGFloat) -> Int { clusterEnd(at: start, width: width) - start + 1 }
    func line(_ range: NSRange) -> LoomShapedLine { line(at: range.location, count: range.length) }
}
