import Foundation
import ColorPalette
import LoomCore
import PlatformServices
import LoomUI
import TelegramCore
import TelegramRust

extension ChatTextSpans {
    public struct Blocks {
        public let quote: PeerNameColors.Colors
        public let code: PlatformColor
        public let pre: PlatformColor
        public let isDark: Bool
        let separatesParagraphs: Bool
        public let syntax: ((_ text: String, _ range: NSRange, _ language: String) -> [(range: NSRange, color: PlatformColor)])?

        public init(quote: PeerNameColors.Colors, code: PlatformColor, pre: PlatformColor, isDark: Bool, separatesParagraphs: Bool = true,
                    syntax: ((_ text: String, _ range: NSRange, _ language: String) -> [(range: NSRange, color: PlatformColor)])? = nil) {
            self.quote = quote
            self.code = code
            self.pre = pre
            self.isDark = isDark
            self.separatesParagraphs = separatesParagraphs
            self.syntax = syntax
        }

        static let headerFont = LoomFont.medium(.text)

        static func syntaxInk(_ index: Int) -> String { "syntax\(index)" }

        public var codeColors: PeerNameColors.Colors { .init(main: code, secondary: nil, tertiary: isDark ? .black : code) }

        func inks(syntax: [(range: NSRange, color: PlatformColor)]) -> [String: PlatformColor] {
            var inks: [String: PlatformColor] = ["quote": quote.main, "block": code, "block3": codeColors.tertiary ?? code, "pre": pre]
            if let secondary = quote.secondary { inks["quote2"] = secondary }
            if let tertiary = quote.tertiary { inks["quote3"] = tertiary }
            for (index, item) in syntax.enumerated() { inks[Self.syntaxInk(index)] = item.color }
            return inks
        }

        func quote(index: Int, collapsable: Bool) -> LoomQuote {
            var quote = LoomQuote(id: "quote\(index)", color: .token("quote"))
            quote.secondary = self.quote.secondary == nil ? nil : .token("quote2")
            quote.tertiary = self.quote.tertiary == nil ? nil : .token("quote3")
            quote.collapsible = collapsable
            return quote
        }

        func pre(index: Int, language: String?) -> LoomQuote {
            var quote = LoomQuote(id: "pre\(index)", color: .token("block"))
            quote.tertiary = .token("block3")
            quote.code = true
            quote.header = header(language)
            return quote
        }

        public func codeHeader(_ language: String?) -> LoomCoreTextBackend.LabelLayout {
            .init(.init(header(language), font: Self.headerFont, color: code.cgColor))
        }

        func header(_ language: String?) -> String {
            (language.flatMap { $0.isEmpty ? nil : $0 } ?? L.context.copy.lowercased()).prefixWithDots(15)
        }
    }

    public var blocks: [(range: NSRange, mark: Mark)] {
        marks.filter { item in
            switch item.mark {
            case .quote, .pre: return true
            default: return false
            }
        }.sorted { $0.range.location < $1.range.location }
    }

    public var hasBlocks: Bool { !blocks.isEmpty }

    static func isBlock(_ type: MessageTextEntityType) -> Bool {
        switch type {
        case .BlockQuote, .Pre: return true
        default: return false
        }
    }

    static let preFace = MessageTextEntityType.Custom(type: -0x707265)

    static func separatingBlocks(_ entities: [MessageTextEntity]) -> [MessageTextEntity] {
        let blocks = entities.enumerated().filter { isBlock($0.element.type) && $0.element.range.lowerBound >= 0 && !$0.element.range.isEmpty }
        let ordered = blocks.sorted { $0.element.range.lowerBound < $1.element.range.lowerBound }
        guard zip(ordered, ordered.dropFirst()).contains(where: { $1.element.range.lowerBound < $0.element.range.upperBound }),
              let lower = ordered.first?.element.range.lowerBound, let upper = blocks.map(\.element.range.upperBound).max() else { return entities }
        var owners = [Int?](repeating: nil, count: upper - lower)
        let applied = blocks.sorted { first, second in
            first.element.range.lowerBound != second.element.range.lowerBound ? first.element.range.lowerBound > second.element.range.lowerBound : first.offset < second.offset
        }
        for (index, entity) in applied {
            for position in entity.range { owners[position - lower] = index }
        }
        var result = entities.filter { !isBlock($0.type) }
        for (index, entity) in blocks {
            guard case .Pre = entity.type else { continue }
            var position = entity.range.lowerBound
            while position < entity.range.upperBound {
                guard owners[position - lower] != index else {
                    position += 1
                    continue
                }
                var end = position + 1
                while end < entity.range.upperBound, owners[end - lower] != index { end += 1 }
                result.append(MessageTextEntity(range: position ..< end, type: preFace))
                position = end
            }
        }
        var start = 0
        while start < owners.count {
            guard let owner = owners[start] else {
                start += 1
                continue
            }
            var end = start + 1
            while end < owners.count, owners[end] == owner { end += 1 }
            result.append(MessageTextEntity(range: lower + start ..< lower + end, type: entities[owner].type))
            start = end
        }
        return result
    }

    static func quoting(_ text: String, entities original: [MessageTextEntity], blocks: Blocks?)
        -> (string: String, entities: [MessageTextEntity], syntax: [(range: NSRange, color: PlatformColor)])? {
        let source = text as NSString
        let length = source.length
        let entities = separatingBlocks(original.map { isBlock($0.type) ? MessageTextEntity(range: $0.range.clamped(to: 0 ..< length), type: $0.type) : $0 })
        var quotes: [(range: NSRange, language: String?, isPre: Bool)] = []
        for entity in concatMessageAttributes(entities) where isBlock(entity.type) {
            let lower = min(max(0, entity.range.lowerBound), length)
            let upper = min(max(lower, entity.range.upperBound), length)
            guard lower < upper else { continue }
            if case let .Pre(language) = entity.type {
                quotes.append((NSRange(location: lower, length: upper - lower), language, true))
            } else {
                quotes.append((NSRange(location: lower, length: upper - lower), nil, false))
            }
        }
        guard !quotes.isEmpty else { return (text, entities, []) }
        guard let blocks else { return nil }
        quotes.sort { $0.range.location < $1.range.location }
        for (previous, next) in zip(quotes, quotes.dropFirst()) where next.range.location < NSMaxRange(previous.range) { return nil }
        var syntax: [(range: NSRange, color: PlatformColor)] = []
        if let highlight = blocks.syntax {
            var pres: [(range: NSRange, language: String)] = []
            for entity in concatMessageAttributes(original) {
                guard case let .Pre(language?) = entity.type else { continue }
                let lower = min(max(0, entity.range.lowerBound), length)
                let upper = min(max(lower, entity.range.upperBound), length)
                if lower < upper { pres.append((NSRange(location: lower, length: upper - lower), language)) }
            }
            for pre in pres.sorted(by: { $0.range.location < $1.range.location }) {
                syntax += highlight(text, pre.range, pre.language)
            }
        }
        guard blocks.separatesParagraphs else { return (text, entities, syntax) }
        var units = Array(text.utf16)
        var origins: [Int?] = Array(0 ..< length)
        var ranges: [NSRange?] = quotes.map(\.range)
        func isNewline(_ unit: UInt16) -> Bool {
            Unicode.Scalar(unit).map { Character($0).isNewline } ?? false
        }
        func shift(after index: Int, by delta: Int) {
            for later in ranges.indices where later > index {
                ranges[later]?.location += delta
            }
        }
        for index in ranges.indices {
            guard var range = ranges[index] else { continue }
            var leading = 0
            while leading < range.length, isNewline(units[range.location + leading]) { leading += 1 }
            var trailing = 0
            while trailing < range.length - leading, isNewline(units[NSMaxRange(range) - 1 - trailing]) { trailing += 1 }
            units.removeSubrange(NSMaxRange(range) - trailing ..< NSMaxRange(range))
            origins.removeSubrange(NSMaxRange(range) - trailing ..< NSMaxRange(range))
            units.removeSubrange(range.location ..< range.location + leading)
            origins.removeSubrange(range.location ..< range.location + leading)
            range.length -= leading + trailing
            shift(after: index, by: -(leading + trailing))
            ranges[index] = range.length > 0 ? range : nil
        }
        for index in ranges.indices {
            guard var range = ranges[index] else { continue }
            if range.location > 0, !isNewline(units[range.location - 1]) {
                units.insert(0x0A, at: range.location)
                origins.insert(nil, at: range.location)
                range.location += 1
                shift(after: index, by: 1)
            }
            if NSMaxRange(range) < units.count, !isNewline(units[NSMaxRange(range)]) {
                units.insert(0x0A, at: NSMaxRange(range))
                origins.insert(nil, at: NSMaxRange(range))
                shift(after: index, by: 1)
            }
            ranges[index] = range
        }
        guard units.count != length || origins.contains(where: { $0 == nil }) else { return (text, entities, syntax) }
        var lowers = [Int](repeating: units.count, count: length + 1)
        var uppers = [Int](repeating: 0, count: length + 1)
        var kept = [Bool](repeating: false, count: length)
        for (position, origin) in origins.enumerated() {
            guard let origin else { continue }
            lowers[origin] = position
            uppers[origin + 1] = position + 1
            kept[origin] = true
        }
        for index in stride(from: length - 1, through: 0, by: -1) where !kept[index] { lowers[index] = lowers[index + 1] }
        for index in stride(from: 1, through: length, by: 1) where !kept[index - 1] { uppers[index] = uppers[index - 1] }
        func mapped(_ range: NSRange) -> NSRange? {
            let lower = lowers[min(max(0, range.location), length)]
            let upper = uppers[min(max(0, NSMaxRange(range)), length)]
            return lower < upper ? NSRange(location: lower, length: upper - lower) : nil
        }
        let remapped = entities.compactMap { entity -> MessageTextEntity? in
            guard let range = mapped(NSRange(location: entity.range.lowerBound, length: max(0, entity.range.upperBound - entity.range.lowerBound))) else { return nil }
            return MessageTextEntity(range: range.location ..< NSMaxRange(range), type: entity.type)
        }
        let string = String(utf16CodeUnits: units, count: units.count)
        return (string, remapped, syntax.compactMap { item in mapped(item.range).map { ($0, item.color) } })
    }

    private func projectedQuoteWords(withAnnotations: Bool) -> [UInt8]? {
        let text = string as NSString, length = text.length
        let sourceRuns = withAnnotations ? spans.rich.runs : [], sourceLinks = withAnnotations ? links : [], sourceEmojis = withAnnotations ? emojis : []
        var words: [UInt32] = [UInt32(length), length > 0 && text.character(at: 0) == 0x0A ? 1 : 0, UInt32(sourceRuns.count), UInt32(marks.count), UInt32(sourceLinks.count), UInt32(sourceEmojis.count)]
        words.reserveCapacity(6 + sourceRuns.count * 3 + marks.count * 3 + sourceLinks.count * 2 + sourceEmojis.count * 2)
        func startWord(_ value: Int) -> UInt32 { value < 0 ? UInt32.max : UInt32(clamping: value) }
        func lenWord(_ value: Int) -> UInt32 { value <= 0 ? 0 : UInt32(clamping: value) }
        for run in sourceRuns {
            words.append(startWord(run.location)); words.append(lenWord(run.length))
            words.append(run.emoji.map { Int($0).flatMap { $0 >= 0 && $0 < Int(UInt32.max - 1) ? UInt32($0 + 1) : nil } ?? UInt32.max } ?? 0)
        }
        for (range, mark) in marks {
            words.append(startWord(range.location)); words.append(lenWord(range.length))
            switch mark {
            case .quote, .pre:
                let s = range.location >= 0 && range.location < length && text.character(at: range.location) == 0x0A ? UInt32(2) : 0
                let end = NSMaxRange(range)
                let e = end >= 0 && end < length && text.character(at: end) == 0x0A ? UInt32(1) : 0
                words.append(1 + s + e)
            default: words.append(0)
            }
        }
        for link in sourceLinks { words.append(startWord(link.range.location)); words.append(lenWord(link.range.length)) }
        for emoji in sourceEmojis { words.append(startWord(emoji.range.location)); words.append(lenWord(emoji.range.length)) }
        return telegram_quote_slices(0, words, words.count * 4).bytes
    }

    public var quoteSplitRanges: [NSRange] {
        guard let bytes = projectedQuoteWords(withAnnotations: false), bytes.count >= 4, bytes.count.isMultiple(of: 4) else { return [] }
        var c = 0
        func next() -> Int { let v = UInt32(bytes[c]) | (UInt32(bytes[c + 1]) << 8) | (UInt32(bytes[c + 2]) << 16) | (UInt32(bytes[c + 3]) << 24); c += 4; return Int(v) }
        let count = next()
        var ranges: [NSRange] = []; ranges.reserveCapacity(count)
        for _ in 0 ..< count {
            ranges.append(NSRange(location: next(), length: next()))
            c += next() * 12; c += next() * 16; c += next() * 12; c += next() * 12
        }
        return ranges
    }

    public var quoteSlices: [(range: NSRange, spans: ChatTextSpans)] {
        guard let bytes = projectedQuoteWords(withAnnotations: true), bytes.count >= 4, bytes.count.isMultiple(of: 4) else { return [] }
        let text = string as NSString, sourceRuns = spans.rich.runs
        var c = 0
        func next() -> Int { let v = UInt32(bytes[c]) | (UInt32(bytes[c + 1]) << 8) | (UInt32(bytes[c + 2]) << 16) | (UInt32(bytes[c + 3]) << 24); c += 4; return Int(v) }
        let count = next()
        var slices: [(range: NSRange, spans: ChatTextSpans)] = []; slices.reserveCapacity(count)
        for _ in 0 ..< count {
            let range = NSRange(location: next(), length: next())
            let ec = next(); var kept: [Emoji] = []; kept.reserveCapacity(ec)
            for _ in 0 ..< ec { kept.append(emojis[next()].moved(to: NSRange(location: next(), length: next()))) }
            let rc = next(); var runs: [LoomRun] = []; runs.reserveCapacity(rc)
            for _ in 0 ..< rc {
                var copy = sourceRuns[next()]; copy.location = next(); copy.length = next()
                let emoji = next(); if emoji > 0 { copy.emoji = "\(emoji - 1)" }
                runs.append(copy)
            }
            let lc = next(); var slicedLinks: [Link] = []; slicedLinks.reserveCapacity(lc)
            for _ in 0 ..< lc { let src = links[next()]; slicedLinks.append(Link(range: NSRange(location: next(), length: next()), value: src.value)) }
            let mc = next(); var slicedMarks: [(range: NSRange, mark: Mark)] = []; slicedMarks.reserveCapacity(mc)
            for _ in 0 ..< mc { let src = marks[next()]; slicedMarks.append((NSRange(location: next(), length: next()), src.mark)) }
            var result = self
            let substring = text.substring(with: range)
            result.spans = runs.isEmpty ? LoomParsedSpans(plain: substring) : LoomParsedSpans(LoomRichText(string: substring, runs: runs))
            result.links = slicedLinks; result.marks = slicedMarks; result.emojis = kept
            slices.append((range, result))
        }
        return slices
    }

    public func slice(_ range: NSRange) -> ChatTextSpans {
        let text = string as NSString
        let bounded = NSIntersectionRange(range, NSRange(location: 0, length: text.length))
        return remapped(to: text.substring(with: bounded)) { part in
            let overlap = NSIntersectionRange(part, bounded)
            return overlap.length > 0 ? NSRange(location: overlap.location - bounded.location, length: overlap.length) : nil
        }
    }

    func remapped(to substring: String, local: (NSRange) -> NSRange?) -> ChatTextSpans {
        var renumbered: [Int: Int] = [:]
        var kept: [Emoji] = []
        for (index, emoji) in emojis.enumerated() {
            guard let range = local(emoji.range), range.length == emoji.range.length else { continue }
            renumbered[index] = kept.count
            kept.append(emoji.moved(to: range))
        }
        let runs = spans.rich.runs.compactMap { run -> LoomRun? in
            guard let part = local(run.range) else { return nil }
            var copy = run
            copy.location = part.location
            copy.length = part.length
            if let id = run.emoji {
                guard let index = Int(id), let moved = renumbered[index] else { return nil }
                copy.emoji = "\(moved)"
            }
            return copy
        }
        var result = self
        result.spans = runs.isEmpty ? LoomParsedSpans(plain: substring) : LoomParsedSpans(LoomRichText(string: substring, runs: runs))
        result.links = links.compactMap { link in local(link.range).map { Link(range: $0, value: link.value) } }
        result.marks = marks.compactMap { item in local(item.range).map { ($0, item.mark) } }
        result.emojis = kept
        return result
    }

    public func quotedParagraph() -> LoomCoreTextBackend.QuotedParagraph? {
        let faces = self.faces ?? LoomCoreTextBackend.NativeFaces(bold: font, italic: font, boldItalic: font, mono: font)
        return LoomCoreTextBackend.quotedParagraph(spans, font: font, ink: color.cgColor, faces: faces, headerFont: Blocks.headerFont)
    }

}
