import Foundation
import InputView
import LoomCore; import LoomUI
import PlatformServices; import FoundationUtils

public struct LoomCaptionContent {
    public struct Link {
        public let range: NSRange
        public let value: Any
    }

    public struct Marker {
        public let range: NSRange
        public let value: Any
    }

    public struct Run {
        public let range: NSRange
        public let font: LoomFont?
        public let color: PlatformColor?
        public let strikethrough: Bool
        public let underline: Bool
        public let embedded: Bool
        public let customEmoji: Bool
    }

    private let source: LoomCaptionSpans
    public let text: String
    public let shaped: LoomCoreTextBackend.Label
    public let runs: [Run]
    public let marks: [Marker]
    public let links: [Link]
    public let hitLinks: [(range: NSRange, target: String)]
    public let blocks: [TextSystem.AttributedParagraphBlock]
    public let blockData: [TextViewBlockQuoteData]
    public let quotes: [NSRange]
    public let spoilers: [NSRange]
    public let formattedDates: [(range: NSRange, date: TextViewFormattedDateData)]

    public var original: NSAttributedString { source.attributed }

    public var spokenText: String {
        guard !marks.isEmpty else { return text.trimmingCharacters(in: .whitespacesAndNewlines) }
        let result = NSMutableString(string: text)
        for mark in marks.reversed() { result.replaceCharacters(in: mark.range, with: "") }
        var spoken = result as String
        spoken = spoken.replacingOccurrences(of: "[ \u{2009}\u{200A}\u{202F}]{2,}", with: " ", options: .regularExpression)
        spoken = spoken.replacingOccurrences(of: " *\n *", with: "\n", options: .regularExpression)
        return spoken.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public func isEqual(to other: LoomCaptionContent) -> Bool {
        func same(_ a: [Any], _ b: [Any]) -> Bool {
            a.count == b.count && zip(a, b).allSatisfy { ($0 as AnyObject).isEqual($1 as AnyObject) }
        }
        return text == other.text && shaped == other.shaped && same(links.map(\.value), other.links.map(\.value))
            && same(marks.map(\.value), other.marks.map(\.value)) && same(blockData, other.blockData)
            && same(formattedDates.map(\.date), other.formattedDates.map(\.date)) && formattedDates.map(\.range) == other.formattedDates.map(\.range)
            && runs.map(\.range) == other.runs.map(\.range)
    }

    public init(_ caption: LoomCaptionSpans) {
        source = caption
        let segments = CaptionSegments(caption)
        text = segments.text
        let runs = segments.runs
        self.runs = runs
        marks = segments.occurrences(.embedded).map { Marker(range: $0.range, value: $0.value) }
        let quoted = segments.occurrences(.quote).compactMap { item in (item.value as? TextViewBlockQuoteData).map { (range: item.range, data: $0) } }
        quotes = quoted.map(\.range)
        blockData = quoted.map(\.data)
        blocks = quoted.map { Self.block($0.data, range: $0.range) }
        spoilers = segments.occurrences(.spoiler).map(\.range)
        formattedDates = segments.occurrences(.formattedDate).compactMap { item in (item.value as? TextViewFormattedDateData).map { (item.range, $0) } }
        let source = text as NSString
        var links: [Link] = []
        var hitLinks: [(range: NSRange, target: String)] = []
        var linkIds: [Int: String] = [:]
        for item in segments.occurrences(.link) {
            let identifier = String(links.count)
            links.append(Link(range: item.range, value: item.value))
            for (index, run) in runs.enumerated() {
                guard let hit = run.range.intersection(item.range), hit.length > 0 else { continue }
                hitLinks.append((hit, identifier))
                linkIds[index] = identifier
            }
        }
        self.links = links
        self.hitLinks = hitLinks
        shaped = LoomCoreTextBackend.Label(spans: runs.enumerated().map { index, run in
            var span = LoomCoreTextBackend.Label.Span(source.substring(with: run.range), font: run.font, color: run.embedded ? .clear : run.color?.cgColor, underline: run.underline)
            span.link = linkIds[index]
            span.identity = index
            return span
        }, color: nil)
    }

    private static func block(_ value: TextViewBlockQuoteData, range: NSRange) -> TextSystem.AttributedParagraphBlock {
        let header = value.header.map { CGSize(width: $0.size.width, height: 20) } ?? .zero
        return .init(range: range, padding: value.space, trailingInset: 20, headerSize: header)
    }

    public func measure(width: CGFloat, lineLimit: Int?, reserve: CGFloat = 0) -> TextSystem.AttributedParagraphShape {
        TextSystem.shapeAttributedParagraph(shaped, width: width, lineLimit: lineLimit, truncationReserve: reserve, blocks: blocks)
    }

    public func codeText(from firstLine: NSRange) -> String {
        var end = NSMaxRange(firstLine)
        while let quote = quotes.first(where: { NSLocationInRange(end, $0) }) {
            end = NSMaxRange(quote)
        }
        return (text as NSString).substring(with: NSRange(location: firstLine.location, length: end - firstLine.location))
    }
}

private struct CaptionSegments {
    enum Kind: Hashable {
        case bold, italic, monospace, strike, strikeStyle, underline, underlineStyle, spoiler
        case textUrl, textMention, quote, customEmoji, embedded, link, code, formattedDate
    }

    struct Segment {
        let range: NSRange
        let font: LoomFont?
        let color: PlatformColor?
        var values: [Kind: AnyObject] = [:]

        func matches(_ other: Segment) -> Bool {
            guard Self.same(font, other.font), color == other.color, values.count == other.values.count else { return false }
            return values.allSatisfy { key, value in other.values[key].map { value.isEqual($0) } ?? false }
        }

        private static func same(_ a: NSObject?, _ b: NSObject?) -> Bool {
            switch (a, b) {
            case (nil, nil): return true
            case let (a?, b?): return a.isEqual(b)
            default: return false
            }
        }
    }

    let text: String
    private let segments: [Segment]
    let runs: [LoomCaptionContent.Run]

    init(_ caption: LoomCaptionSpans) {
        var spanRanges: [(range: NSRange, span: LoomCoreTextBackend.Label.Span)] = []
        var length = 0
        for span in caption.spans where !span.text.isEmpty {
            let count = (span.text as NSString).length
            spanRanges.append((NSRange(location: length, length: count), span))
            length += count
        }
        text = caption.spans.map(\.text).joined()
        let formats = caption.formats.filter { $0.range.length > 0 && $0.range.location >= 0 && NSMaxRange($0.range) <= length }
        var cuts = Set([0, length])
        for item in spanRanges { cuts.insert(item.range.location) }
        for item in formats {
            cuts.insert(item.range.location)
            cuts.insert(NSMaxRange(item.range))
        }
        let points = cuts.sorted()
        var spanIndex = 0
        var segments: [Segment] = []
        for (lower, upper) in zip(points, points.dropFirst()) where lower < upper {
            while spanIndex + 1 < spanRanges.count, NSMaxRange(spanRanges[spanIndex].range) <= lower { spanIndex += 1 }
            let span = spanRanges.isEmpty ? nil : spanRanges[spanIndex].span
            var segment = Segment(range: NSRange(location: lower, length: upper - lower), font: span?.font, color: span?.color.map { PlatformColor($0) })
            for (range, format) in formats where range.location <= lower && upper <= NSMaxRange(range) {
                for (kind, value) in Self.values(format) { segment.values[kind] = value }
            }
            segments.append(segment)
        }
        self.segments = segments
        var runs: [LoomCaptionContent.Run] = []
        var start = 0
        while start < segments.count {
            var end = start + 1
            while end < segments.count, segments[end].matches(segments[start]) { end += 1 }
            let first = segments[start]
            let range = NSRange(location: first.range.location, length: NSMaxRange(segments[end - 1].range) - first.range.location)
            runs.append(LoomCaptionContent.Run(range: range, font: first.font, color: first.color, strikethrough: first.values[.strikeStyle] != nil,
                            underline: first.values[.underlineStyle] != nil || first.values[.underline] != nil,
                            embedded: first.values[.embedded] != nil, customEmoji: first.values[.customEmoji] != nil))
            start = end
        }
        self.runs = runs
    }

    func occurrences(_ kind: Kind) -> [(range: NSRange, value: AnyObject)] {
        var result: [(range: NSRange, value: AnyObject)] = []
        for segment in segments {
            guard let value = segment.values[kind] else { continue }
            if let last = result.last, NSMaxRange(last.range) == segment.range.location, last.value.isEqual(value) {
                result[result.count - 1].range.length += segment.range.length
            } else {
                result.append((segment.range, value))
            }
        }
        return result
    }

    private static func values(_ format: LoomCaptionSpans.Format) -> [(Kind, AnyObject)] {
        let flag = NSNumber(value: true)
        switch format {
        case .bold: return [(.bold, flag)]
        case .italic: return [(.italic, flag)]
        case .monospace: return [(.monospace, flag)]
        case .strikethrough: return [(.strikeStyle, flag), (.strike, flag)]
        case .underline: return [(.underlineStyle, flag), (.underline, flag)]
        case .linkUnderline: return [(.underlineStyle, flag)]
        case .spoiler: return [(.spoiler, flag)]
        case let .textUrl(url): return [(.textUrl, TextInputTextUrlAttribute(url: url))]
        case let .textMention(mention): return [(.textMention, mention)]
        case let .quote(data): return [(.quote, data)]
        case let .customEmoji(emoji): return [(.customEmoji, emoji)]
        case let .embedded(item): return [(.embedded, item)]
        case let .link(value): return [(.link, value as AnyObject)]
        case let .formattedDate(data): return [(.formattedDate, data)]
        case let .codeLanguage(language): return [(.code, language as NSString)]
        }
    }
}
