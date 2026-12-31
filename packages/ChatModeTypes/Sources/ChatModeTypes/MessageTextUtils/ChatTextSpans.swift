import Foundation
import InlineText
import PlatformServices; import FoundationUtils; import Colors
import LoomApp; import LoomCore
import LoomUI
#if canImport(PlatformTextMac)
import PlatformTextMac
#endif
import TelegramCore
import TelegramRust

public struct ChatTextSpans {
    public internal(set) var spans: LoomParsedSpans
    public private(set) var color: PlatformColor
    public let font: LoomFont
    public internal(set) var faces: LoomCoreTextBackend.NativeFaces?
    public internal(set) var links: [Link] = []
    public internal(set) var marks: [(range: NSRange, mark: Mark)] = []
    public internal(set) var emojis: [Emoji] = []
    public internal(set) var blockStyle: Blocks?

    public struct Emoji {
        public private(set) var range: NSRange
        public let fileId: Int64
        public let text: String
        public let sticker: InlineStickerItem
        public let spoken: String?

        init(range: NSRange, fileId: Int64, file: TelegramMediaFile?, text: String, tint: PlatformColor? = nil, spoken: String? = nil) {
            self.range = range
            self.fileId = fileId
            self.text = text
            self.spoken = spoken
            sticker = InlineStickerItem(source: .attribute(.init(fileId: fileId, file: file, emoji: text, color: tint)))
        }

        init(range: NSRange, sticker: InlineStickerItem, text: String) {
            self.range = range
            if case let .attribute(emoji) = sticker.source {
                fileId = emoji.fileId
            } else {
                fileId = 0
            }
            self.text = text
            self.sticker = sticker
            spoken = nil
        }

        func moved(to range: NSRange) -> Emoji {
            var copy = self
            copy.range = range
            return copy
        }
    }

    public enum EmojiSource {
        case embedded([EngineMedia.Id: EngineRawMedia])
        case dropped
    }

    public struct Link {
        public let range: NSRange
        public let value: Any
    }

    public enum Mark {
        case bold
        case italic
        case strikethrough
        case underline
        case textUrl(String)
        case textMention(EnginePeer.Id)
        case monospace
        case spoiler
        case quote(collapsable: Bool)
        case pre(language: String?)
        case formattedDate(TextViewFormattedDateData)
    }

    public var string: String { spans.string }
    public var hasStyles: Bool { !marks.isEmpty }
    public var spoilerRanges: [NSRange] { marks.compactMap { if case .spoiler = $0.mark { return $0.range } else { return nil } } }

    public init(_ text: String, color: PlatformColor, font: LoomFont) {
        self.init(LoomParsedSpans(plain: text), color: color, font: font)
    }

    public init(_ spans: LoomParsedSpans, color: PlatformColor, font: LoomFont, faces: LoomCoreTextBackend.NativeFaces? = nil) {
        self.spans = spans
        self.color = color
        self.font = font
        self.faces = faces
    }

    public init?(plan: Value?, color: PlatformColor) {
        guard let plan else { return nil }
        let rich = LoomSpans.parse(plan)
        guard let run = rich.runs.first, let size = run.size.map({ CGFloat($0) }) else { return nil }
        let font: LoomFont
        switch run.weight {
        case "medium": font = .medium(size)
        case "semibold": font = .semibold(size)
        case nil, "regular": font = .normal(size)
        default: return nil
        }
        self.init(LoomParsedSpans(LoomRichText(string: rich.string, runs: [])), color: color, font: font)
    }

    public init?(message text: String, marksSorted: Bool = false, entities: [MessageTextEntity], fontSize: CGFloat, color: PlatformColor, linkColor: PlatformColor? = nil,
                 codeColor: PlatformColor? = nil, spoilers: Bool = false, emoji: EmojiSource? = nil, blocks: Blocks? = nil,
                 dates: ((MessageTextEntityType.DateTimeFormat?, Int32) -> TextViewFormattedDateData)? = nil,
                 underlineLinks: Bool = false, link: ((MessageTextEntityType, String) -> Any?)? = nil) {
        let normalized = marksSorted ? text : text.sortedMarks
        guard !entities.isEmpty else {
            self.init(normalized, color: color, font: .normal(fontSize))
            return
        }
        guard let quoted = Self.quoting(normalized, entities: entities, blocks: blocks) else { return nil }
        guard let embedded = Self.embeddingEmoji(quoted.string, entities: quoted.entities, syntax: quoted.syntax, emoji: emoji) else { return nil }
        let string = embedded.string
        guard let styled = Self.styleRuns(embedded.entities, string: string, links: linkColor == nil || codeColor == nil ? nil : link,
                                          spoilers: spoilers, emojis: embedded.emojis.map(\.range), blocks: blocks, syntax: embedded.syntax,
                                          dates: linkColor == nil ? nil : dates, underlineLinks: underlineLinks) else { return nil }
        var inks: [String: PlatformColor] = [:]
        if let linkColor { inks["link"] = linkColor }
        if let codeColor { inks["code"] = codeColor }
        if let blocks { inks.merge(blocks.inks(syntax: embedded.syntax)) { current, _ in current } }
        let faces = LoomCoreTextBackend.NativeFaces(bold: .bold(fontSize), italic: .italic(fontSize), boldItalic: .boldItalic(fontSize), mono: .code(fontSize), inks: inks.mapValues(\.cgColor))
        self.init(styled.runs.isEmpty ? LoomParsedSpans(plain: string) : LoomParsedSpans(LoomRichText(string: string, runs: styled.runs)),
                  color: color, font: .normal(fontSize), faces: faces)
        self.links = styled.links
        self.marks = styled.marks
        self.emojis = embedded.emojis
        self.blockStyle = blocks
    }

    private static let clown = "🤡"

    private static func embeddingEmoji(_ source: String, entities: [MessageTextEntity], syntax: [(range: NSRange, color: PlatformColor)], emoji: EmojiSource?)
        -> (string: String, entities: [MessageTextEntity], syntax: [(range: NSRange, color: PlatformColor)], emojis: [Emoji])? {
        let text = source as NSString
        let length = text.length
        var placed: [(lower: Int, upper: Int, fileId: Int64)] = []
        var rest: [MessageTextEntity] = []
        for entity in entities {
            guard case let .CustomEmoji(_, fileId) = entity.type else {
                rest.append(entity)
                continue
            }
            switch emoji {
            case nil: return nil
            case .dropped?: continue
            case .embedded?:
                let lower = min(max(0, entity.range.lowerBound), length)
                let upper = min(max(lower, entity.range.upperBound), length)
                if lower < upper { placed.append((lower, upper, fileId)) }
            }
        }
        guard case let .embedded(media)? = emoji, !placed.isEmpty else { return (source, rest, syntax, []) }
        var mapped = [Int64](repeating: 0, count: 1 + placed.count * 3 + (rest.count + syntax.count) * 2)
        if placed.count == 1 {
            let item = placed[0], delta = 2 - (placed[0].upper - placed[0].lower)
            func map(_ position: Int) -> Int64 { let p = min(max(0, position), length); return Int64(p <= item.lower ? p : p < item.upper ? item.lower + 2 : p + delta) }
            mapped[0] = 1; mapped[2] = Int64(item.lower); mapped[3] = Int64(item.lower + 2)
            for (index, entity) in rest.enumerated() { let start = 4 + index * 2; mapped[start] = map(entity.range.lowerBound); mapped[start + 1] = max(mapped[start], map(entity.range.upperBound)) }
            for (index, span) in syntax.enumerated() { let start = 4 + (rest.count + index) * 2; mapped[start] = map(span.range.location); mapped[start + 1] = max(mapped[start], map(NSMaxRange(span.range))) }
        } else {
            var input = [Int64(placed.count)]
            input.reserveCapacity(mapped.count - placed.count)
            for item in placed { input.append(Int64(item.lower)); input.append(Int64(item.upper)) }
            for item in rest { input.append(Int64(item.range.lowerBound)); input.append(Int64(item.range.upperBound)) }
            for item in syntax { input.append(Int64(item.range.location)); input.append(Int64(NSMaxRange(item.range))) }
            guard telegram_text_emoji_ranges(UInt64(length), input, input.count * 8, &mapped, mapped.count * 8) == TELEGRAM_RUST_DONE else { return nil }
        }
        let width = (clown as NSString).length
        var string = ""
        var cursor = 0
        var emojis: [Emoji] = []
        for index in 0..<Int(mapped[0]) {
            let item = placed[Int(mapped[1 + 3 * index])]
            string += text.substring(with: NSRange(location: cursor, length: item.lower - cursor))
            let file = media[EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: item.fileId)] as? TelegramMediaFile
            emojis.append(Emoji(range: NSRange(location: Int(mapped[2 + 3 * index]), length: width), fileId: item.fileId, file: file,
                                text: text.substring(with: NSRange(location: item.lower, length: item.upper - item.lower))))
            string += clown
            cursor = item.upper
        }
        string += text.substring(with: NSRange(location: cursor, length: length - cursor))
        let offset = 1 + placed.count * 3
        let remapped = rest.enumerated().map { index, entity in
            let start = offset + index * 2
            return MessageTextEntity(range: Int(mapped[start])..<Int(mapped[start + 1]), type: entity.type)
        }
        let shifted = syntax.enumerated().compactMap { index, item -> (range: NSRange, color: PlatformColor)? in
            let start = offset + (rest.count + index) * 2, lower = Int(mapped[start]), upper = Int(mapped[start + 1])
            return upper > lower ? (NSRange(location: lower, length: upper - lower), item.color) : nil
        }
        return (string, remapped, shifted, emojis)
    }

    public func recolored(_ ink: PlatformColor) -> ChatTextSpans {
        let token = "recolored"
        var result = self
        result.color = ink
        result.spans = spans.recolored(.token(token))
        result.faces = faces.map {
            LoomCoreTextBackend.NativeFaces(bold: $0.bold, italic: $0.italic, boldItalic: $0.boldItalic, mono: $0.mono, inks: [token: ink.cgColor], named: $0.named)
        }
        return result
    }

    public func face(at index: Int) -> LoomFont {
        let run = spans.rich.runs.last { $0.location <= index && index < $0.location + $0.length }
        return run.flatMap(face(of:)) ?? font
    }

    public func ink(at index: Int) -> PlatformColor {
        let run = spans.rich.runs.last { $0.location <= index && index < $0.location + $0.length }
        return run.flatMap(ink(of:)) ?? color
    }

    public struct Segment {
        public let text: String
        public let color: PlatformColor?
        public let font: LoomFont?
        public let link: Any?
        public let strike: Bool

        public init(_ text: String, color: PlatformColor? = nil, font: LoomFont? = nil, link: Any? = nil, strike: Bool = false) {
            self.text = text
            self.color = color
            self.font = font
            self.link = link
            self.strike = strike
        }
    }

    public init(segments: [Segment], color: PlatformColor, font: LoomFont) {
        var result = ChatTextSpans("", color: color, font: font)
        for segment in segments {
            let range = NSRange(location: 0, length: segment.text.utf16.count)
            var struck = LoomRun(location: 0, length: range.length)
            struck.strike = true
            let face = segment.font ?? font
            var part = segment.strike && range.length > 0
                ? ChatTextSpans(LoomParsedSpans(LoomRichText(string: segment.text, runs: [struck])), color: segment.color ?? color, font: face,
                                faces: LoomCoreTextBackend.NativeFaces(bold: face, italic: face, boldItalic: face, mono: face))
                : ChatTextSpans(segment.text, color: segment.color ?? color, font: face)
            if segment.strike, range.length > 0 { part.marks = [(range, .strikethrough)] }
            if let link = segment.link, range.length > 0 { part.links = [Link(range: range, value: link)] }
            result = result.appending(part)
        }
        self = result
    }

    public static func linking(_ segments: [Segment], links detected: [(range: NSRange, value: Any)], color: PlatformColor) -> [Segment] {
        let links = detected.map { (range: $0.range, link: $0.value, color: Optional(color)) }
        guard !links.isEmpty else { return segments }
        var result: [Segment] = []
        var offset = 0
        for segment in segments {
            let text = segment.text as NSString
            let piece = { (range: NSRange, color: PlatformColor?, link: Any?) in
                Segment(text.substring(with: range), color: color, font: segment.font, link: link, strike: segment.strike)
            }
            var cursor = 0
            for link in links {
                let start = max(link.range.location - offset, cursor)
                let end = min(NSMaxRange(link.range) - offset, text.length)
                guard start < end else { continue }
                if start > cursor { result.append(piece(NSRange(location: cursor, length: start - cursor), segment.color, segment.link)) }
                result.append(piece(NSRange(location: start, length: end - start), link.color ?? segment.color, link.link))
                cursor = end
            }
            if cursor < text.length { result.append(piece(NSRange(location: cursor, length: text.length - cursor), segment.color, segment.link)) }
            offset += text.length
        }
        return result
    }

    public init(_ text: String, color: PlatformColor, font: LoomFont, styles: [(range: NSRange, color: PlatformColor?, font: LoomFont?, link: Any?)]) {
        let source = text as NSString
        var segments: [Segment] = []
        var cursor = 0
        for style in styles.sorted(by: { $0.range.location < $1.range.location })
        where style.range.location >= cursor && style.range.length > 0 && NSMaxRange(style.range) <= source.length {
            if style.range.location > cursor { segments.append(Segment(source.substring(with: NSRange(location: cursor, length: style.range.location - cursor)))) }
            segments.append(Segment(source.substring(with: style.range), color: style.color, font: style.font, link: style.link))
            cursor = NSMaxRange(style.range)
        }
        if cursor < source.length { segments.append(Segment(source.substring(from: cursor))) }
        self.init(segments: segments, color: color, font: font)
    }

    public func appending(_ other: ChatTextSpans) -> ChatTextSpans {
        var fonts: [LoomFont] = []
        var inks: [PlatformColor] = []
        let length = (string as NSString).length
        let runs = explicitRuns(offset: 0, emojiOffset: 0, base: (font, color), fonts: &fonts, inks: &inks)
            + other.explicitRuns(offset: length, emojiOffset: emojis.count, base: (font, color), fonts: &fonts, inks: &inks)
        let joined = string + other.string
        let named = Dictionary(uniqueKeysWithValues: fonts.enumerated().map { ("f\($0.offset)", $0.element) })
        let blockInks = blockStyle == nil && other.blockStyle == nil ? [:] : (faces?.inks ?? [:]).merging(other.faces?.inks ?? [:]) { current, _ in current }
        let tokens = blockInks.merging(inks.enumerated().map { ("c\($0.offset)", $0.element.cgColor) }) { _, new in new }
        var result = ChatTextSpans(runs.isEmpty ? LoomParsedSpans(plain: joined) : LoomParsedSpans(LoomRichText(string: joined, runs: runs)), color: color, font: font,
                                   faces: LoomCoreTextBackend.NativeFaces(bold: font, italic: font, boldItalic: font, mono: font, inks: tokens, named: named))
        let shift = { (range: NSRange) in NSRange(location: range.location + length, length: range.length) }
        result.links = links + other.links.map { Link(range: shift($0.range), value: $0.value) }
        result.marks = marks + other.marks.map { (shift($0.range), $0.mark) }
        result.emojis = emojis + other.emojis.map { $0.moved(to: shift($0.range)) }
        result.blockStyle = blockStyle ?? other.blockStyle
        return result
    }

    func face(of run: LoomRun) -> LoomFont? {
        guard let faces else { return nil }
        if let name = run.fontName, let face = faces.named[name] { return face }
        if run.mono || run.code { return faces.mono }
        if run.weight != nil { return run.italic ? faces.boldItalic : faces.bold }
        return run.italic ? faces.italic : nil
    }

    func ink(of run: LoomRun) -> PlatformColor? {
        guard case let .token(name)? = run.color else { return nil }
        return (faces?.inks[name]).map { PlatformColor($0) }
    }

    public var labelSpans: [LoomCoreTextBackend.Label.Span] {
        let text = string as NSString
        return pieces.map { piece in
            .init(text.substring(with: piece.range), font: piece.run.flatMap(face(of:)) ?? font, color: (piece.run.flatMap(ink(of:)) ?? color)?.cgColor)
        }
    }

    private var pieces: [(range: NSRange, run: LoomRun?)] {
        let length = (string as NSString).length
        var pieces: [(range: NSRange, run: LoomRun?)] = []
        var cursor = 0
        for run in spans.rich.runs.sorted(by: { $0.location < $1.location }) where run.location >= cursor && run.length > 0 && run.location + run.length <= length {
            if run.location > cursor { pieces.append((NSRange(location: cursor, length: run.location - cursor), nil)) }
            pieces.append((run.range, run))
            cursor = run.location + run.length
        }
        if cursor < length { pieces.append((NSRange(location: cursor, length: length - cursor), nil)) }
        return pieces
    }

    static func reference<T: Equatable>(_ value: T, base: T, prefix: String, in table: inout [T]) -> String? {
        guard value != base else { return nil }
        if !table.contains(value) { table.append(value) }
        return table.firstIndex(of: value).map { "\(prefix)\($0)" }
    }

    private func explicitRuns(offset: Int, emojiOffset: Int, base: (font: LoomFont, color: PlatformColor), fonts: inout [LoomFont], inks: inout [PlatformColor]) -> [LoomRun] {
        return pieces.compactMap { piece in
            var run = LoomRun(location: piece.range.location + offset, length: piece.range.length)
            run.fontName = Self.reference(piece.run.flatMap(face(of:)) ?? font, base: base.font, prefix: "f", in: &fonts)
            run.color = Self.reference(piece.run.flatMap(ink(of:)) ?? color, base: base.color, prefix: "c", in: &inks).map { .token($0) }
            run.strike = piece.run?.strike ?? false
            run.underline = piece.run?.underline ?? false
            if let id = piece.run?.emoji.flatMap({ Int($0) }) { run.emoji = "\(id + emojiOffset)" }
            run.quote = piece.run?.quote
            return run.fontName != nil || run.color != nil || run.strike || run.underline || run.emoji != nil || run.quote != nil ? run : nil
        }
    }

    public init(boldMarked text: String, color: PlatformColor, font: LoomFont, bold: LoomFont, linkColor: PlatformColor? = nil, link: ((String) -> Any?)? = nil) {
        var string = text
        var targets: [(range: NSRange, target: String)] = []
        if link != nil {
            string = ""
            var offset = 0
            LoomMarkdown.forEachLinkRun(text, keepUnmatchedBrackets: false) { label, target in
                let length = label.utf16.count
                if let target { targets.append((NSRange(location: offset, length: length), target)) }
                string.append(label)
                offset += length
            }
        }
        let plan = ChatBoldPlan(string, targets: targets.map(\.range))
        var styled = StyleMarks()
        for piece in plan.pieces where piece.bold { styled.add(piece.range, flags: 65) }
        var links: [Link] = []
        for (index, range) in plan.targets {
            if let value = link?(targets[index].target) { links.append(Link(range: NSRange(range), value: value)) }
            styled.add(range, ink: "link")
        }
        let plain = plan.plain
        let runs = styled.runs()
        let faces = LoomCoreTextBackend.NativeFaces(bold: bold, italic: .italic(font.pointSize), boldItalic: bold, mono: .code(font.pointSize),
                                                    inks: linkColor.map { ["link": $0.cgColor] } ?? [:])
        self.init(runs.isEmpty ? LoomParsedSpans(plain: plain) : LoomParsedSpans(LoomRichText(string: plain, runs: runs)), color: color, font: font, faces: faces)
        self.links = links
    }

    struct StyleMarks {
        var raw: [Int32] = [], inks: [String] = [], quotes: [LoomQuote] = []
        private var inkMap: [String: Int32] = [:], quoteMap: [LoomQuote: Int32] = [:]

        private static func index<T: Hashable>(_ value: T, in items: inout [T], map: inout [T: Int32]) -> Int32 {
            if items.count < 8 {
                if let i = items.firstIndex(of: value) { return Int32(i) }
                let idx = Int32(items.count); items.append(value)
                if items.count == 8 { for (k, v) in items.enumerated() { map[v] = Int32(k) } }
                return idx
            }
            if let idx = map[value] { return idx }
            let idx = Int32(items.count); items.append(value); map[value] = idx; return idx
        }

        mutating func add(_ range: Range<Int>, flags: Int32 = 0, emoji: Int32 = -1, ink: String? = nil, quote: LoomQuote? = nil) {
            let inkIndex = ink.map { Self.index($0, in: &inks, map: &inkMap) } ?? -1
            let quoteIndex = quote.map { Self.index($0, in: &quotes, map: &quoteMap) } ?? -1
            raw.append(Int32(clamping: range.lowerBound)); raw.append(Int32(clamping: range.upperBound))
            raw.append(flags); raw.append(emoji); raw.append(inkIndex); raw.append(quoteIndex)
        }

        func runs() -> [LoomRun] {
            let count = raw.count / 6
            guard count > 0 else { return [] }
            var output = [Int32](repeating: 0, count: 1 + count * 12)
            guard telegram_text_runs(0, raw, raw.count * 4, &output, output.count * 4) == TELEGRAM_RUST_DONE else { return [] }
            let n = Int(output[0])
            guard n > 0, 1 + n * 6 <= output.count else { return [] }
            var result: [LoomRun] = []; result.reserveCapacity(n)
            for i in 0 ..< n {
                let b = 1 + i * 6, f = output[b + 2]
                var run = LoomRun(location: Int(output[b]), length: Int(output[b + 1]))
                if (f & 1) != 0 { run.weight = "bold" }
                if (f & 2) != 0 { run.italic = true }
                if (f & 4) != 0 { run.mono = true }
                if (f & 8) != 0 { run.strike = true }
                if (f & 16) != 0 { run.underline = true }
                if (f & 32) != 0 { run.spoiler = true }
                let e = output[b + 3]; if e >= 0 { run.emoji = "\(e)" }
                let k = Int(output[b + 4]); if k >= 0, k < inks.count { run.color = .token(inks[k]) }
                let q = Int(output[b + 5]); if q >= 0, q < quotes.count { run.quote = quotes[q] }
                result.append(run)
            }
            return result
        }
    }

    static func styleRuns(_ entities: [MessageTextEntity], string: String,
                          links resolve: ((MessageTextEntityType, String) -> Any?)?, spoilers: Bool = false,
                          emojis: [NSRange] = [], blocks: Blocks? = nil,
                          syntax: [(range: NSRange, color: PlatformColor)] = [],
                          dates: ((MessageTextEntityType.DateTimeFormat?, Int32) -> TextViewFormattedDateData)? = nil, underlineLinks: Bool = false) -> (runs: [LoomRun], links: [Link], marks: [(range: NSRange, mark: Mark)])? {
        let source = string as NSString
        let length = source.length
        var styled = StyleMarks()
        var links: [Link] = []
        var marks: [(range: NSRange, mark: Mark)] = []
        for entity in entities {
            guard case .Spoiler = entity.type else { continue }
            guard spoilers else { return nil }
            let lower = min(max(0, entity.range.lowerBound), length)
            let upper = min(entity.range.upperBound, length)
            guard lower < upper else { continue }
            marks.append((NSRange(location: lower, length: upper - lower), .spoiler))
            styled.add(lower ..< upper, flags: 16)
        }
        for (index, range) in emojis.enumerated() {
            styled.add(range.location ..< NSMaxRange(range), emoji: Int32(index))
        }
        for entity in concatMessageAttributes(entities).sorted(by: { $0.range.lowerBound > $1.range.lowerBound }) {
            let lower = min(max(0, entity.range.lowerBound), length)
            let upper = min(entity.range.upperBound, length)
            guard lower < upper else { continue }
            let range = NSRange(location: lower, length: upper - lower)
            switch entity.type {
            case .Bold: marks.append((range, .bold)); styled.add(lower ..< upper, flags: 65)
            case .Italic: marks.append((range, .italic)); styled.add(lower ..< upper, flags: 130)
            case .Strikethrough: marks.append((range, .strikethrough)); styled.add(lower ..< upper, flags: 4)
            case .Underline: marks.append((range, .underline)); styled.add(lower ..< upper, flags: 8)
            case .Unknown, .Spoiler: continue
            case Self.preFace: styled.add(lower ..< upper, flags: 192, ink: "pre")
            case let .FormattedDate(format, date):
                guard let dates else { return nil }
                marks.append((range, .formattedDate(dates(format, date))))
                styled.add(lower ..< upper, ink: "link")
            case let .BlockQuote(collapsable):
                guard let blocks else { return nil }
                marks.append((range, .quote(collapsable: collapsable)))
                styled.add(lower ..< upper, quote: blocks.quote(index: marks.count, collapsable: collapsable))
            case let .Pre(language):
                guard let blocks else { return nil }
                marks.append((range, .pre(language: language)))
                styled.add(lower ..< upper, flags: 192, ink: "pre", quote: blocks.pre(index: marks.count, language: language))
            case .Url, .Email, .TextUrl, .Mention, .TextMention, .BotCommand, .Hashtag, .BankCard, .PhoneNumber, .TonAddress, .Code, .Custom:
                guard let resolve else { return nil }
                let value = resolve(entity.type, source.substring(with: range))
                if let value {
                    links.append(Link(range: range, value: value))
                    if underlineLinks {
                        switch entity.type {
                        case .Url, .Email, .Mention, .Hashtag, .TextUrl, .TextMention: styled.add(lower ..< upper, flags: 8)
                        default: break
                        }
                    }
                }
                switch entity.type {
                case .Code: marks.append((range, .monospace)); styled.add(lower ..< upper, flags: 192, ink: "code")
                case let .TextUrl(url): marks.append((range, .textUrl(url))); styled.add(lower ..< upper, ink: "link")
                case let .TextMention(peerId): marks.append((range, .textMention(peerId))); styled.add(lower ..< upper, ink: "link")
                case .TonAddress: styled.add(lower ..< upper, ink: "link")
                default: guard value != nil else { continue }; styled.add(lower ..< upper, ink: "link")
                }
            default: return nil
            }
        }
        for (index, item) in syntax.enumerated() where item.range.length > 0 && NSMaxRange(item.range) <= length {
            styled.add(item.range.location ..< NSMaxRange(item.range), ink: Blocks.syntaxInk(index))
        }
        return (styled.runs(), links, marks)
    }

    public var singleLine: LoomCoreTextLayout? {
        layout(width: .greatestFiniteMagnitude, lines: 1, alignment: .leading, mode: .singleLine)
    }

    public func layout(width: CGFloat, lines: Int = 0, alignment: LoomTextAlignment = .natural,
                       mode: LoomTextLineMode = .compact, truncation: LoomTextTruncation = .end,
                       systemBaseline: Bool = true) -> LoomCoreTextLayout? {
        var request = LoomTextRequest(text: spans, font: FontSpec(size: font.pointSize), maxWidth: width, lineLimit: lines,
                                      alignment: alignment, truncation: truncation)
        request.lineMode = mode
        request.alignsToSystemBaseline = systemBaseline
        request.pixelScale = emojis.isEmpty ? nil : System.backingScale
        return LoomCoreTextBackend.shared.coreLayout(request, theme: .light, nativeFont: font, nativeInk: color.cgColor, nativeFaces: faces)
    }

    public func decorated(_ host: LoomHostTextLayout, strokesLink: ((Any, String) -> Bool)? = nil,
                          highlight: (range: NSRange, color: PlatformColor)? = nil) -> LoomHostTextLayout {
        var strokes = highlight.map { ChatCompactTextLayout.highlights($0.range, color: $0.color.cgColor, lines: host.lines, origins: host.origins, lineHeight: host.lineHeight) } ?? []
        guard faces != nil, !spans.isPlain else { return strokes.isEmpty ? host : host.withFills(host.fills, backgroundFills: host.backgroundFills + strokes) }
        let decorated = spans.rich.runs.filter { ($0.strike || $0.underline) && $0.emoji == nil }
        if let strokesLink {
            let plain = host.string
            for link in links.sorted(by: { $0.range.location < $1.range.location }) where link.range.length > 0 && NSMaxRange(link.range) <= plain.length {
                guard strokesLink(link.value, plain.substring(with: link.range)) else { continue }
                let ink = ink(at: link.range.location).cgColor
                for (line, origin) in zip(host.lines, host.origins) {
                    for span in line.spans(of: link.range) {
                        let left = floor(span.minX)
                        strokes.append((CGRect(x: origin.x + left, y: origin.y + 1, width: ceil(span.maxX) - left, height: 1), ink))
                    }
                }
            }
        }
        guard !decorated.isEmpty || !strokes.isEmpty else { return host }
        var fills: [(rect: CGRect, color: LoomColor)] = []
        for (line, origin) in zip(host.lines, host.origins) {
            let lineRange = line.stringRange
            let bounds = lineRange
            for run in decorated {
                guard let range = bounds.intersection(run.range), range.length > 0 else { continue }
                let ink = (ink(of: run) ?? color).cgColor
                for span in line.spans(of: range) {
                    let lower = floor(span.minX)
                    let upper = ceil(span.maxX)
                    if run.strike {
                        let face = face(of: run) ?? font
                        fills.append((CGRect(x: origin.x + lower, y: origin.y - face.capHeight / 2, width: upper - lower, height: .borderSize), ink))
                    }
                    if run.underline {
                        fills.append((CGRect(x: origin.x + lower, y: origin.y + 1, width: upper - lower, height: .borderSize), ink))
                    }
                }
            }
        }
        return host.withFills(fills, backgroundFills: strokes)
    }
}

struct ChatBoldPlan {
    typealias Piece = (source: Range<Int>, range: Range<Int>, bold: Bool)
    let plain: String, pieces: [Piece], targets: [(Int, Range<Int>)]

    init(_ text: String, targets: [NSRange] = []) {
        let length = text.utf16.count
        if !text.utf8.contains(42) {
            plain = text
            pieces = [(source: 0 ..< length, range: 0 ..< length, bold: false)]
            self.targets = targets.enumerated().compactMap { $0.element.length > 0 ? ($0.offset, $0.element.location ..< NSMaxRange($0.element)) : nil }
            return
        }
        var input: [UInt8] = []
        for range in targets { input.append(littleEndian: Int64(range.location)); input.append(littleEndian: Int64(NSMaxRange(range))) }
        input += text.utf8
        var output = [Int64](repeating: 0, count: 2 + 4 * (length / 2 + 1) + 3 * targets.count)
        let state = telegram_bold_mark_plan(UInt64(targets.count), input, input.count, &output, output.count * 8)
        precondition(state == TELEGRAM_RUST_DONE)
        let source = text as NSString
        pieces = (0 ..< Int(output[0])).map { i in
            let at = 2 + 4 * i, start = Int(output[at]), range = Int(output[at + 1]) ..< Int(output[at + 2])
            return (source: start ..< (start + range.count), range: range, bold: output[at + 3] != 0)
        }
        plain = pieces.map { source.substring(with: NSRange($0.source)) }.joined()
        let offset = 2 + 4 * pieces.count
        self.targets = (0 ..< Int(output[1])).map { i in
            let at = offset + 3 * i
            return (Int(output[at]), Int(output[at + 1]) ..< Int(output[at + 2]))
        }
    }
}
