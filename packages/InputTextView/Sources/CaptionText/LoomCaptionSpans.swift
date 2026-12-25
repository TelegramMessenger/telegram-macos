import Foundation
import LoomCore
import LoomUI

public struct LoomCaptionSpans {
    public enum Format {
        case bold
        case italic
        case monospace
        case strikethrough
        case underline
        case linkUnderline
        case spoiler
        case textUrl(String)
        case textMention(AnyObject)
        case quote(TextViewBlockQuoteData)
        case customEmoji(AnyObject)
        case embedded(AnyObject)
        case link(Any)
        case codeLanguage(String)
        case formattedDate(TextViewFormattedDateData)
    }

    public let spans: [LoomCoreTextBackend.Label.Span]
    public let formats: [(range: NSRange, format: Format)]

    public init(spans: [LoomCoreTextBackend.Label.Span], formats: [(range: NSRange, format: Format)]) {
        self.spans = spans
        self.formats = formats
    }
}

extension LoomCaptionSpans {
    public var sections: [LoomCaptionContent] { quoteSplitRanges.map { LoomCaptionContent(slice($0)) } }

    public var quoteSplitRanges: [NSRange] {
        let text = spans.map(\.text).joined() as NSString
        var quoted = IndexSet()
        for (range, format) in formats where range.length > 0 {
            if case .quote = format { quoted.insert(integersIn: range.location ..< min(NSMaxRange(range), text.length)) }
        }
        return Self.splitQuoteRanges(in: text, quoted: quoted)
    }

    package static func splitQuoteRanges(in text: NSString, quoted: IndexSet) -> [NSRange] {
        var results: [NSRange] = []
        var rangeStart = 0
        func appendRange(until end: Int, trimLeadingNewline: Bool) {
            if trimLeadingNewline, rangeStart < end, text.character(at: rangeStart) == 0x0A {
                rangeStart += 1
            }
            if rangeStart < end {
                results.append(NSRange(location: rangeStart, length: end - rangeStart))
            }
            rangeStart = end
        }
        for run in quoted.rangeView {
            appendRange(until: run.lowerBound, trimLeadingNewline: true)
            if run.upperBound < text.length { appendRange(until: run.upperBound, trimLeadingNewline: false) }
        }
        appendRange(until: text.length, trimLeadingNewline: true)
        return results
    }

    public func slice(_ range: NSRange) -> LoomCaptionSpans {
        var sliced: [LoomCoreTextBackend.Label.Span] = []
        var location = 0
        for span in spans {
            let units = Array(span.text.utf16)
            let lower = max(range.location, location), upper = min(NSMaxRange(range), location + units.count)
            if lower < upper {
                sliced.append(span.replacingText(String(decoding: units[(lower - location) ..< (upper - location)], as: UTF16.self)))
            }
            location += units.count
        }
        let moved = formats.compactMap { item -> (range: NSRange, format: Format)? in
            guard let clipped = item.range.intersection(range), clipped.length > 0 else { return nil }
            return (NSRange(location: clipped.location - range.location, length: clipped.length), item.format)
        }
        return LoomCaptionSpans(spans: sliced, formats: moved)
    }
}
