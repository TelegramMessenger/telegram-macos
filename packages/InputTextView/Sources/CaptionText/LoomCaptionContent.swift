import Foundation
import FoundationUtils
import LoomCore
import LoomUI
import TelegramRust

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
        public let ink: LoomColor?
        public let strikethrough: Bool
        public let underline: Bool
        public let embedded: Bool
        public let customEmoji: Bool
    }

    public let source: LoomCaptionSpans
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

    public var spokenText: String {
        guard !marks.isEmpty else { return text.trimmingCharacters(in: .whitespacesAndNewlines) }
        let result = NSMutableString(string: text)
        for mark in marks.reversed() { result.replaceExactly(in: mark.range, with: "") }
        return spokenTextCleanup(result as String).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public func isEqual(to other: LoomCaptionContent) -> Bool {
        func same(_ a: [Any], _ b: [Any]) -> Bool {
            a.count == b.count && zip(a, b).allSatisfy { isSameCaptionValue($0 as AnyObject, $1 as AnyObject) }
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
            var span = LoomCoreTextBackend.Label.Span(source.substring(with: run.range), font: run.font, color: run.embedded ? .clear : run.ink, underline: run.underline)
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

private func isSameCaptionValue(_ a: AnyObject, _ b: AnyObject) -> Bool {
    #if canImport(ObjectiveC)
    return a.isEqual(b)
    #else
    if a === b { return true }
    guard let a = a as? AnyHashable, let b = b as? AnyHashable else { return false }
    return a == b
    #endif
}

private struct CaptionSegments {
    enum Kind: Int32 {
        case bold, italic, monospace, strike, underline, linkUnderline, spoiler
        case textUrl, textMention, quote, customEmoji, embedded, link, code, formattedDate
    }

    let text: String
    let runs: [LoomCaptionContent.Run]
    private var lists: [Kind: [(range: NSRange, value: AnyObject)]] = [:]

    init(_ caption: LoomCaptionSpans) {
        text = caption.spans.map(\.text).joined()
        let spans = caption.spans.filter { !$0.text.isEmpty }
        if spans.count == 1, caption.formats.isEmpty, let span = spans.first {
            runs = [.init(range: NSRange(location: 0, length: text.utf16.count), font: span.font, ink: span.color,
                          strikethrough: false, underline: false, embedded: false, customEmoji: false)]
            return
        }
        var fonts: [LoomFont] = [], inks: [LoomColor] = []
        func key<T: Equatable>(_ value: T?, in values: inout [T]) -> Int32 {
            guard let value else { return -1 }
            if let index = values.firstIndex(of: value) { return Int32(index) }
            values.append(value)
            return Int32(values.count - 1)
        }
        var input = spans.flatMap { [Int32($0.text.utf16.count), key($0.font, in: &fonts), key($0.color, in: &inks)] }
        let length = text.utf16.count
        var objects: [AnyObject] = []
        #if canImport(ObjectiveC)
        var keys: [Kind: [AnyObject]] = [:]
        #else
        var equal: [AnyHashable: Int32] = [:], identities: [ObjectIdentifier: Int32] = [:]
        #endif
        for (range, format) in caption.formats where range.length > 0 && range.location >= 0 && range.location <= length - range.length {
            let (kind, value) = Self.value(format)
            let id: Int32
            if kind.rawValue < Kind.textUrl.rawValue || caption.formats.count == 1 { id = 0 } else {
                #if canImport(ObjectiveC)
                let index = keys[kind, default: []].firstIndex { isSameCaptionValue($0, value) } ?? keys[kind, default: []].count
                if index == keys[kind, default: []].count { keys[kind, default: []].append(value) }
                id = Int32(index)
                #else
                let identity = ObjectIdentifier(value), hashable = value as? AnyHashable
                id = identities[identity] ?? hashable.flatMap { equal[$0] } ?? Int32(objects.count)
                identities[identity] = id
                if let hashable { equal[hashable] = id }
                #endif
            }
            objects.append(value)
            input += [Int32(range.location), Int32(NSMaxRange(range)), kind.rawValue, id]
        }
        guard !spans.isEmpty else { runs = []; return }
        var output = [Int32](repeating: 0, count: 6 + 4 * spans.count + 14 * objects.count)
        let status = telegram_caption_segments(UInt64(spans.count), input, input.count * 4, &output, output.count * 4)
        precondition(status == TELEGRAM_RUST_DONE)
        var cursor = 6
        func range() -> NSRange { NSRange(location: Int(output[cursor]), length: Int(output[cursor + 1] - output[cursor])) }
        runs = (0 ..< Int(output[0])).map { _ in
            defer { cursor += 4 }
            let span = spans[Int(output[cursor + 2])], flags = output[cursor + 3]
            return .init(range: range(), font: span.font, ink: span.color, strikethrough: flags & 1 != 0,
                         underline: flags & 2 != 0, embedded: flags & 4 != 0, customEmoji: flags & 8 != 0)
        }
        for (index, kind) in [Kind.embedded, .quote, .spoiler, .formattedDate, .link].enumerated() {
            lists[kind] = (0 ..< Int(output[index + 1])).map { _ in
                defer { cursor += 3 }
                return (range(), objects[Int(output[cursor + 2])])
            }
        }
    }

    func occurrences(_ kind: Kind) -> [(range: NSRange, value: AnyObject)] { lists[kind] ?? [] }

    private static func value(_ format: LoomCaptionSpans.Format) -> (Kind, AnyObject) {
        let flag = NSNumber(value: true)
        switch format {
        case .bold: return (.bold, flag)
        case .italic: return (.italic, flag)
        case .monospace: return (.monospace, flag)
        case .strikethrough: return (.strike, flag)
        case .underline: return (.underline, flag)
        case .linkUnderline: return (.linkUnderline, flag)
        case .spoiler: return (.spoiler, flag)
        case let .textUrl(url): return (.textUrl, url as NSString)
        case let .textMention(mention): return (.textMention, mention)
        case let .quote(data): return (.quote, data)
        case let .customEmoji(emoji): return (.customEmoji, emoji)
        case let .embedded(item): return (.embedded, item)
        case let .link(value): return (.link, value as AnyObject)
        case let .formattedDate(data): return (.formattedDate, data)
        case let .codeLanguage(language): return (.code, language as NSString)
        }
    }
}
