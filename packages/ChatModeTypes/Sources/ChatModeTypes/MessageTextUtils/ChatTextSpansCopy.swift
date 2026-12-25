import Foundation
import ChatInputText
import LoomCore
import LoomUI; import PlatformServices; import FoundationUtils
import TelegramCore

extension ChatTextSpans: ChatTextValue {
    public static let linkKey = "NSLink"

    public var linkRuns: [(range: NSRange, value: Any)] {
        let length = (string as NSString).length
        return links.filter { $0.range.length > 0 && NSMaxRange($0.range) <= length }.sorted { $0.range.location < $1.range.location }.map { ($0.range, $0.value) }
    }

    public var dateRuns: [(range: NSRange, data: TextViewFormattedDateData)] {
        let length = (string as NSString).length
        return marks.compactMap { range, mark in
            guard NSMaxRange(range) <= length, case let .formattedDate(data) = mark else { return nil }
            return (range, data)
        }
    }

    public var markKeys: Set<String> {
        let length = (string as NSString).length
        var keys: Set<String> = []
        if links.contains(where: { NSMaxRange($0.range) <= length }) { keys.insert(ChatTextSpans.linkKey) }
        for (range, mark) in marks where NSMaxRange(range) <= length {
            switch mark {
            case .textUrl: keys.insert(TextInputAttributes.textUrl.rawValue)
            case .textMention: keys.insert(TextInputAttributes.textMention.rawValue)
            case .monospace, .pre: keys.insert(TextInputAttributes.monospace.rawValue)
            case .bold: keys.insert(TextInputAttributes.bold.rawValue)
            case .italic: keys.insert(TextInputAttributes.italic.rawValue)
            case .strikethrough: keys.formUnion([.strikethroughStyle, TextInputAttributes.strikethrough].map(\.rawValue))
            case .underline: keys.insert(TextInputAttributes.underline.rawValue)
            case .spoiler: keys.insert(TextInputAttributes.spoiler.rawValue)
            case .formattedDate: keys.insert(TextInputAttributes.formattedDate.rawValue)
            case .quote: break
            }
        }
        if blockStyle != nil {
            for block in blocks where NSMaxRange(block.range) <= length {
                keys.insert(TextInputAttributes.quote.rawValue)
                if case .pre = block.mark { keys.insert(TextInputAttributes.code.rawValue) }
            }
        }
        for emoji in emojis where NSMaxRange(emoji.range) <= length {
            keys.formUnion([TextInputAttributes.customEmoji.rawValue, TextInputAttributes.embedded.rawValue])
            if emoji.spoken != nil { keys.insert(SpokenText.spokenTextAttribute.rawValue) }
        }
        return keys
    }

    public var substitutions: [(range: NSRange, original: String)] {
        let length = (string as NSString).length
        return emojis.filter { $0.range.length > 0 && NSMaxRange($0.range) <= length && !$0.text.isEmpty }
            .sorted { $0.range.location < $1.range.location }.map { ($0.range, $0.text) }
    }

    public func color(at index: Int) -> PlatformColor? {
        index >= 0 && index < (string as NSString).length ? ink(at: index) : nil
    }

    public var spoken: String {
        let length = (string as NSString).length
        return SpokenText.spokenText(string, embedded: emojis.filter { NSMaxRange($0.range) <= length }.map { ($0.range, $0.spoken) })
    }
    private func runRange(at index: Int) -> NSRange {
        let length = (string as NSString).length
        var lower = 0
        var upper = length
        func bound(_ value: Int) {
            if value <= index { lower = max(lower, value) } else { upper = min(upper, value) }
        }
        func bound(_ range: NSRange) {
            bound(range.location)
            bound(NSMaxRange(range))
        }
        marks.forEach { bound($0.range) }
        links.forEach { bound($0.range) }
        emojis.forEach { bound($0.range) }
        spans.rich.runs.forEach { bound($0.range) }
        if blockStyle != nil { blocks.forEach { bound($0.range) } }
        return NSRange(location: lower, length: max(0, upper - lower))
    }

    public func link(at index: Int) -> (value: Any, range: NSRange)? {
        links.last { NSLocationInRange(index, $0.range) }.map { ($0.value, runRange(at: index)) }
    }

    public func textUrl(at index: Int) -> String? {
        for (range, mark) in marks.reversed() where NSLocationInRange(index, range) {
            if case let .textUrl(url) = mark { return url }
        }
        return nil
    }

    public func formattedDate(at index: Int) -> (data: TextViewFormattedDateData, range: NSRange)? {
        for (range, mark) in marks.reversed() where NSLocationInRange(index, range) {
            if case let .formattedDate(data) = mark { return (data, runRange(at: index)) }
        }
        return nil
    }

    public func quoteRange(at index: Int) -> NSRange? {
        guard blockStyle != nil else { return nil }
        return blocks.last { NSLocationInRange(index, $0.range) && NSMaxRange($0.range) <= (string as NSString).length }?.range
    }

    public func substitutionRange(at index: Int) -> NSRange? {
        func rest(_ range: NSRange) -> NSRange { NSRange(location: index, length: NSMaxRange(range) - index) }
        if let emoji = emojis.first(where: { NSLocationInRange(index, $0.range) }) { return rest(emoji.range) }
        for (range, mark) in marks where NSLocationInRange(index, range) {
            if case .formattedDate = mark { return rest(range) }
        }
        return nil
    }

    public func copy(_ range: NSRange, trims: Bool, linkURL: (Any) -> String?) -> ChatTextCopy? {
        copy(string, range: range, trims: trims, linkURL: linkURL)
    }
}

extension ChatTextSpans {
    public func copy(_ shown: String, range: NSRange, trims: Bool = true, linkURL: (Any) -> String?) -> ChatTextCopy? {
        let source = string as NSString
        guard source.isEqual(to: shown), range.location >= 0, NSMaxRange(range) <= source.length else { return nil }
        let fragment = trims ? ChatTextCopy.trimmed(source.substring(with: range)) : source.substring(with: range)
        let length = (fragment as NSString).length
        let window = NSRange(location: range.location + (trims ? ChatTextCopy.leadingTrimmed(source, range: range) : 0), length: length)
        guard NSMaxRange(window) <= NSMaxRange(range) else { return nil }
        let kept = source.substring(with: window)
        guard (trims ? ChatTextCopy.separated(kept) : kept) == fragment else { return nil }
        return copyCells(window, linkURL: linkURL).map { $0.applied(to: fragment) }
    }

    private func copyCells(_ window: NSRange, linkURL: (Any) -> String?) -> CopyCells? {
        let source = string as NSString
        var cells = CopyCells(count: window.length)
        func local(_ range: NSRange) -> Range<Int>? {
            guard let clipped = range.intersection(window), clipped.length > 0 else { return nil }
            return clipped.location - window.location ..< NSMaxRange(clipped) - window.location
        }
        let codeBlocks = blockStyle == nil ? [] : blocks.filter { block in
            guard NSMaxRange(block.range) <= source.length, case .pre = block.mark else { return false }
            return true
        }.map(\.range)
        for (range, mark) in marks {
            guard let span = local(range) else { continue }
            for index in span {
                switch mark {
                case .bold: cells.flags[index].insert(.bold)
                case .italic: cells.flags[index].insert(.italic)
                case .strikethrough: cells.flags[index].insert(.strikethrough)
                case .underline: cells.flags[index].insert(.underline)
                case .spoiler: cells.flags[index].insert(.spoiler)
                case .monospace, .pre:
                    if !codeBlocks.contains(where: { NSLocationInRange(window.location + index, $0) }) { cells.flags[index].insert(.code) }
                case let .textUrl(url): cells.urls[index] = url
                case let .textMention(peerId): cells.mentions[index] = peerId.id._internalGetInt64Value()
                case .quote, .formattedDate: break
                }
            }
        }
        if blockStyle != nil {
            for (id, block) in blocks.enumerated() where NSMaxRange(block.range) <= source.length {
                guard let span = local(block.range) else { continue }
                for index in span {
                    switch block.mark {
                    case let .pre(language): cells.languages[index] = language ?? ""
                    case let .quote(collapsable): cells.quotes[index] = CopyCells.Quote(id: id, collapsed: collapsable)
                    default: break
                    }
                }
            }
        }
        var bounds = Set([window.location, NSMaxRange(window)])
        func bound(_ range: NSRange) {
            bounds.insert(range.location)
            bounds.insert(NSMaxRange(range))
        }
        marks.forEach { bound($0.range) }
        links.forEach { bound($0.range) }
        emojis.forEach { bound($0.range) }
        spans.rich.runs.forEach { bound($0.range) }
        let cuts = bounds.filter { $0 >= window.location && $0 <= NSMaxRange(window) }.sorted()
        for link in links where NSMaxRange(link.range) <= source.length {
            guard let url = linkURL(link.value) else { continue }
            for (lower, upper) in zip(cuts, cuts.dropFirst()) where lower >= link.range.location && upper <= NSMaxRange(link.range) {
                if url != source.substring(with: NSRange(location: lower, length: upper - lower)) {
                    for index in lower - window.location ..< upper - window.location { cells.urls[index] = url }
                }
            }
        }
        for emoji in emojis where NSMaxRange(emoji.range) <= source.length {
            guard local(emoji.range) != nil else { continue }
            guard emoji.range.location >= window.location, NSMaxRange(emoji.range) <= NSMaxRange(window),
                  !cuts.contains(where: { $0 > emoji.range.location && $0 < NSMaxRange(emoji.range) }) else { return nil }
            let range = emoji.range.location - window.location ..< NSMaxRange(emoji.range) - window.location
            if case let .attribute(attribute) = emoji.sticker.source {
                cells.emojis.append((range, attribute.emoji, attribute.fileId, attribute.file, true))
            } else {
                cells.emojis.append((range, emoji.text, emoji.fileId, nil, false))
            }
        }
        return cells
    }
}

private struct CopyCells {
    struct Flags: OptionSet {
        let rawValue: UInt8
        static let bold = Flags(rawValue: 1 << 0)
        static let italic = Flags(rawValue: 1 << 1)
        static let strikethrough = Flags(rawValue: 1 << 2)
        static let underline = Flags(rawValue: 1 << 3)
        static let spoiler = Flags(rawValue: 1 << 4)
        static let code = Flags(rawValue: 1 << 5)
    }

    struct Quote: Equatable {
        let id: Int
        let collapsed: Bool
    }

    var flags: [Flags]
    var urls: [String?]
    var mentions: [Int64?]
    var languages: [String?]
    var quotes: [Quote?]
    var emojis: [(range: Range<Int>, text: String, fileId: Int64, file: TelegramMediaFile?, replaces: Bool)] = []

    init(count: Int) {
        flags = Array(repeating: [], count: count)
        urls = Array(repeating: nil, count: count)
        mentions = Array(repeating: nil, count: count)
        languages = Array(repeating: nil, count: count)
        quotes = Array(repeating: nil, count: count)
    }

    func applied(to fragment: String) -> ChatTextCopy {
        let text = NSMutableString(string: fragment)
        let replaced = emojis.filter(\.replaces).sorted { $0.range.lowerBound < $1.range.lowerBound }
        for emoji in replaced.reversed() {
            text.replaceExactly(in: NSRange(location: emoji.range.lowerBound, length: emoji.range.count), with: emoji.text)
        }
        func moved(_ position: Int) -> Int {
            position + replaced.filter { $0.range.upperBound <= position }.reduce(0) { $0 + ($1.text as NSString).length - $1.range.count }
        }
        func moved(_ range: Range<Int>) -> Range<Int> {
            moved(range.lowerBound) ..< moved(range.upperBound)
        }
        var attributes: [ChatTextInputAttribute] = []
        func runs<T: Equatable>(_ values: [T?], _ make: (Range<Int>, T) -> ChatTextInputAttribute) {
            var start = 0
            while start < values.count {
                guard let value = values[start] else {
                    start += 1
                    continue
                }
                var end = start + 1
                while end < values.count, values[end] == value { end += 1 }
                attributes.append(make(moved(start ..< end), value))
                start = end
            }
        }
        let styles: [(Flags, (Range<Int>) -> ChatTextInputAttribute)] = [(.bold, { .bold($0) }), (.italic, { .italic($0) }), (.strikethrough, { .strikethrough($0) }),
                                                                         (.underline, { .underline($0) }), (.spoiler, { .spoiler($0) }), (.code, { .code($0) })]
        for (flag, make) in styles {
            runs(flags.map { $0.contains(flag) ? true : nil }) { range, _ in make(range) }
        }
        runs(urls) { .url($0, $1) }
        runs(mentions) { .uid($0, $1) }
        runs(languages) { .pre($0, $1) }
        runs(quotes) { .quote($0, $1.collapsed) }
        for emoji in emojis {
            attributes.append(.animated(moved(emoji.range), emoji.text, emoji.fileId, emoji.file, nil))
        }
        return ChatTextCopy(text: text as String, attributes: attributes)
    }
}
