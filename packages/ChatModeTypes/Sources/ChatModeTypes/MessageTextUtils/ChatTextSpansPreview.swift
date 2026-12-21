import AppKit
import InlineStickerLayer
import InputView
import LoomCore
import LoomAppKit; import ColorEquality; import FoundationUtils
import LoomUI
import TelegramCore
import TelegramMediaImages
import TelegramTheme

extension ChatTextSpans {
    public struct Paragraph {
        public let quoted: LoomCoreTextBackend.QuotedParagraph?
        public let embedded: [Any]
        let plain: LoomCoreTextBackend.Label
        public let spans: ChatTextSpans

        public func layout(width: CGFloat, lineLimit: Int = 0, cutouts: TelegramTextLayout.Cutouts = .init(), alignment: NSTextAlignment = .left,
                           isBigEmoji: Bool = false, centersOnlyFirstLine: Bool = false) -> TelegramTextLayout {
            guard let quoted else {
                return TelegramTextLayout(plain, width: width, lineLimit: lineLimit, alignment: alignment, cutouts: cutouts, isBigEmoji: isBigEmoji,
                                          centersOnlyFirstLine: centersOnlyFirstLine, value: spans)
            }
            return TelegramTextLayout(quoted, embedded: embedded, width: width, lineLimit: lineLimit, cutouts: cutouts, alignment: alignment,
                                      isBigEmoji: isBigEmoji, centersOnlyFirstLine: centersOnlyFirstLine, value: spans)
        }
    }

    public var paragraph: Paragraph {
        let plain = LoomCoreTextBackend.Label(string, font: font, color: color)
        guard let quoted = quotedParagraph() else { return Paragraph(quoted: nil, embedded: [], plain: plain, spans: self) }
        let embedded = quoted.emojis.map { emoji -> Any in
            Int(emoji.id).flatMap { emojis.indices.contains($0) ? emojis[$0].sticker : nil } ?? NSNull()
        }
        return Paragraph(quoted: quoted, embedded: embedded, plain: plain, spans: self)
    }

    public init(preview: ChatListPreviewText, color: NSColor? = nil, keepsFaces: Bool = true) {
        let font = NSFont.normal(.text)
        let length = preview.length
        let source = preview.text as NSString
        var styled: [(range: Range<Int>, apply: (inout Style) -> Void)] = []
        var icons: [(range: Range<Int>, apply: (inout Style) -> Void)] = []
        var emojis: [Emoji] = []
        var inks: [String: NSColor] = [:]
        for mark in preview.marks {
            let lower = min(max(0, mark.location), length)
            let upper = min(max(lower, mark.location + mark.length), length)
            guard lower < upper else { continue }
            let range = NSRange(location: lower, length: upper - lower)
            switch mark.style {
            case .peer where color == nil:
                inks["peer"] = theme.chatList.peerTextColor
                styled.append((lower ..< upper, { $0.ink = "peer" }))
            case .draft where color == nil:
                inks["draft"] = theme.colors.redUI
                styled.append((lower ..< upper, { $0.ink = "draft" }))
            case .italic where keepsFaces:
                styled.append((lower ..< upper, { $0.face = .italic }))
            case .mono where keepsFaces:
                styled.append((lower ..< upper, { $0.face = .mono }))
            case .strike:
                styled.append((lower ..< upper, { $0.strike = true }))
            case let .emoji(fileId, original, file):
                let index = emojis.count
                emojis.append(Emoji(range: range, fileId: fileId, file: file, text: original))
                styled.append((lower ..< upper, { $0.emoji = index }))
            case let .icon(name):
                let icon = ChatListPreviewText.iconEmoji(name)
                let index = emojis.count
                emojis.append(Emoji(range: range, fileId: icon.fileId, file: icon.file, text: source.substring(with: range)))
                icons.append((lower ..< upper, { $0 = Style(); $0.emoji = index }))
            case .service, .date, .peer, .draft, .italic, .mono:
                continue
            }
        }
        let runs = Self.runs(styled + icons)
        let faces = LoomCoreTextBackend.NativeFaces(bold: font, italic: .italic(.text), boldItalic: font, mono: .code(.text), inks: inks)
        self.init(runs.isEmpty ? LoomParsedSpans(plain: preview.text) : LoomParsedSpans(LoomRichText(string: preview.text, runs: runs)),
                  color: color ?? theme.chatList.grayTextColor, font: font, faces: faces)
        self.emojis = emojis
    }

    public static func icon(_ name: String, color: NSColor, font: NSFont) -> ChatTextSpans {
        let file = TelegramMediaFile(fileId: .init(namespace: 0, id: arc4random64()), partialReference: nil,
                                     resource: LocalBundleResource(name: name, ext: "", color: color, resize: false), previewRepresentations: [],
                                     videoThumbnails: [], immediateThumbnailData: nil, mimeType: "bundle/jpeg", size: nil, attributes: [],
                                     alternativeRepresentations: [])
        return embedded(file, color: color, font: font)
    }

    public func replacingFirst(_ symbol: String, with replacement: ChatTextSpans) -> ChatTextSpans {
        let text = string as NSString
        let range = text.range(of: symbol)
        guard range.location != NSNotFound else { return self }
        let tail = NSMaxRange(range)
        return slice(NSRange(location: 0, length: range.location)).appending(replacement).appending(slice(NSRange(location: tail, length: text.length - tail)))
    }

    public static func embedded(_ file: TelegramMediaFile, color: NSColor, font: NSFont, tint: NSColor? = nil) -> ChatTextSpans {
        customEmoji(file.fileId.id, file: file, color: color, font: font, tint: tint, spoken: file.currencySpokenText)
    }

    public static func customEmoji(_ fileId: Int64, file: TelegramMediaFile? = nil, color: NSColor, font: NSFont, tint: NSColor? = nil, spoken: String? = nil,
                                   text: String? = nil) -> ChatTextSpans {
        let clown = ChatListPreviewText.clown
        var run = LoomRun(location: 0, length: (clown as NSString).length)
        run.emoji = "0"
        var result = ChatTextSpans(LoomParsedSpans(LoomRichText(string: clown, runs: [run])), color: color, font: font,
                                   faces: LoomCoreTextBackend.NativeFaces(bold: font, italic: font, boldItalic: font, mono: font))
        result.emojis = [Emoji(range: run.range, fileId: fileId, file: file, text: text ?? clown, tint: tint, spoken: spoken)]
        return result
    }

    public func previewPrefix(lines: Int) -> ChatTextSpans {
        let count = max(1, lines)
        let length = (string as NSString).length
        guard length > 0 else { return self }
        let (end, removals) = string.previewBounds(visibleCharacters: count * String.previewCharactersPerLine,
                                                   markBudget: count * String.previewMarksPerLine) { index in
            emojis.first { NSLocationInRange(index, $0.range) }?.range
        }
        var result = end < length ? slice(NSRange(location: 0, length: end)) : self
        for removal in removals.reversed() where removal.location < (result.string as NSString).length {
            result = result.deleting(removal)
        }
        return result
    }

    public func deleting(_ removed: NSRange) -> ChatTextSpans {
        let text = string as NSString
        let bounded = NSIntersectionRange(removed, NSRange(location: 0, length: text.length))
        guard bounded.length > 0 else { return self }
        func position(_ value: Int) -> Int {
            value <= bounded.location ? value : max(bounded.location, value - bounded.length)
        }
        return remapped(to: text.replacingCharacters(in: bounded, with: "")) { range in
            let lower = position(range.location)
            let upper = position(NSMaxRange(range))
            return upper > lower ? NSRange(location: lower, length: upper - lower) : nil
        }
    }

    public func overlaying(links detected: [(range: NSRange, value: Any)], color linkColor: NSColor) -> ChatTextSpans? {
        let length = (string as NSString).length
        let added = detected.filter { $0.range.location >= 0 && $0.range.length > 0 && NSMaxRange($0.range) <= length }
        guard !added.isEmpty else { return self }
        let ranges = added.map(\.range)
        let sorted = spans.rich.runs.sorted { $0.location < $1.location }
        let splitsEmoji = sorted.contains { run in
            run.emoji != nil && ranges.contains { NSIntersectionRange($0, run.range).length > 0 && NSIntersectionRange($0, run.range).length < run.length }
        }
        guard !splitsEmoji else { return nil }
        let token = "detectedLink"
        var points = Set<Int>([0, length])
        for run in sorted { points.insert(run.location); points.insert(NSMaxRange(run.range)) }
        for range in ranges { points.insert(range.location); points.insert(NSMaxRange(range)) }
        let bounds = points.sorted()
        let runs = zip(bounds, bounds.dropFirst()).compactMap { lower, upper -> LoomRun? in
            guard lower < upper else { return nil }
            var run = sorted.last { $0.location <= lower && upper <= NSMaxRange($0.range) } ?? LoomRun(location: lower, length: upper - lower)
            run.location = lower
            run.length = upper - lower
            if ranges.contains(where: { $0.location <= lower && upper <= NSMaxRange($0) }) { run.color = .token(token) }
            return run.isPlain ? nil : run
        }
        let base = faces ?? LoomCoreTextBackend.NativeFaces(bold: font, italic: font, boldItalic: font, mono: font)
        let inks = base.inks.merging([token: linkColor]) { _, new in new }
        var result = ChatTextSpans(LoomParsedSpans(LoomRichText(string: string, runs: runs)), color: color, font: font,
                                   faces: LoomCoreTextBackend.NativeFaces(bold: base.bold, italic: base.italic, boldItalic: base.boldItalic, mono: base.mono,
                                                                          inks: inks, named: base.named))
        var kept: [Link] = []
        for link in links {
            var pieces = [link.range]
            for range in ranges {
                pieces = pieces.flatMap { piece -> [NSRange] in
                    let overlap = NSIntersectionRange(piece, range)
                    guard overlap.length > 0 else { return [piece] }
                    return [NSRange(location: piece.location, length: overlap.location - piece.location),
                            NSRange(location: NSMaxRange(overlap), length: NSMaxRange(piece) - NSMaxRange(overlap))].filter { $0.length > 0 }
                }
            }
            kept += pieces.map { Link(range: $0, value: link.value) }
        }
        kept += added.map { Link(range: $0.range, value: $0.value) }
        result.links = kept.sorted { $0.range.location < $1.range.location }
        result.marks = marks
        result.emojis = emojis
        result.blockStyle = blockStyle
        return result
    }
}

extension ChatTextSpans {
    public static func loomWeight(_ font: NSFont) -> String {
        let traits = font.fontDescriptor.object(forKey: .traits) as? [NSFontDescriptor.TraitKey: Any]
        let weight = (traits?[.weight] as? CGFloat) ?? 0
        if weight >= NSFont.Weight.bold.rawValue - 0.01 { return "bold" }
        if weight >= NSFont.Weight.semibold.rawValue - 0.01 { return "semibold" }
        if weight >= NSFont.Weight.medium.rawValue - 0.01 { return "medium" }
        return "regular"
    }

    public static func loomColor(_ color: NSColor) -> String {
        color.loomDeviceRGBHex(uppercase: false, fallback: "text")
    }

    public func displayRecords(emojis found: inout [String: TextInputTextCustomEmojiAttribute]) -> Value {
        if let records = records(emojis: &found) { return records }
        let span: [String: Value] = ["text": .string(string), "size": .double(Double(font.pointSize)),
                                     "weight": .string(Self.loomWeight(font)), "color": .string(Self.loomColor(color))]
        return .list([.record(LoomRecord(span))])
    }

    public func records(emojis found: inout [String: TextInputTextCustomEmojiAttribute]) -> Value? {
        let length = (string as NSString).length
        guard length > 0 else { return .list([]) }
        guard blockStyle == nil else { return nil }
        let runs = spans.rich.runs.filter { $0.location >= 0 && $0.length > 0 && NSMaxRange($0.range) <= length }
        let plain = runs.isEmpty || (runs.count == 1 && runs[0].isPlain)
        for run in runs {
            guard run.background == nil, run.image == nil, run.quote == nil, !run.badge, !run.block, run.link == nil,
                  run.size == nil, run.kern == nil, !run.rounded else { return nil }
            if let name = run.fontName, faces?.named[name] == nil { return nil }
            if run.color != nil, ink(of: run) == nil { return nil }
        }
        let struck = marks.compactMap { if case .strikethrough = $0.mark { return $0.range } else { return nil } }
        let spoilers = spoilerRanges
        let placed = emojis.filter { NSMaxRange($0.range) <= length }
        var bounds: Set<Int> = [0, length]
        for range in runs.map(\.range) + struck + spoilers + placed.map(\.range) {
            bounds.insert(min(max(0, range.location), length))
            bounds.insert(min(max(0, NSMaxRange(range)), length))
        }
        func covers(_ range: NSRange, _ lower: Int, _ upper: Int) -> Bool {
            range.location <= lower && upper <= NSMaxRange(range)
        }
        let source = string as NSString
        let points = bounds.sorted()
        var out: [[String: Value]] = []
        var merges = false
        for (lower, upper) in zip(points, points.dropFirst()) where lower < upper {
            let run = plain ? nil : runs.last { covers($0.range, lower, upper) }
            let emoji = placed.last { covers($0.range, lower, upper) }
            let face = run.flatMap(face(of:)) ?? font
            let ink: NSColor
            if run?.emoji != nil {
                ink = .clear
            } else {
                ink = run.flatMap(ink(of:)) ?? color
            }
            var span: [String: Value] = [
                "size": .double(Double(face.pointSize)),
                "weight": .string(Self.loomWeight(face)),
                "color": .string(Self.loomColor(ink)),
            ]
            let traits = face.fontDescriptor.symbolicTraits
            if traits.contains(.italic) { span["italic"] = .bool(true) }
            if traits.contains(.monoSpace) { span["mono"] = .bool(true) }
            if (run?.strike == true && run?.emoji == nil) || struck.contains(where: { covers($0, lower, upper) }) { span["strike"] = .bool(true) }
            if run?.underline == true { span["underline"] = .bool(true) }
            if spoilers.contains(where: { covers($0, lower, upper) }) { span["spoiler"] = .bool(true) }
            if let emoji {
                if case let .attribute(attribute) = emoji.sticker.source {
                    let id = "chatAccessory:emoji:\(attribute.fileId)"
                    found[id] = attribute
                    span["emoji"] = .string(id)
                } else {
                    span["embedded"] = .bool(true)
                }
            }
            let text = source.substring(with: NSRange(location: lower, length: upper - lower))
            if merges, let last = out.last, emoji == nil, case let .string(previous)? = last["text"] {
                var head = last
                head["text"] = nil
                if head == span {
                    out[out.count - 1]["text"] = .string(previous + text)
                    continue
                }
            }
            span["text"] = .string(text)
            out.append(span)
            merges = emoji == nil
        }
        return .list(out.prefix(LoomSpans.maxSpans).map { .record(LoomRecord($0)) })
    }
}
