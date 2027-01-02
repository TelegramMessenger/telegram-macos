import Foundation
import InlineText
import ChatInputText
import LoomCore
import PlatformServices; import FoundationUtils
import LoomUI
import TelegramCore
import TelegramMediaImages
import TelegramTheme
import TelegramRust

extension ChatTextSpans {
    public struct Paragraph {
        public let quoted: LoomCoreTextBackend.QuotedParagraph?
        public let embedded: [Any]
        let plain: LoomCoreTextBackend.Label
        public let spans: ChatTextSpans

        public func layout(width: CGFloat, lineLimit: Int = 0, cutouts: TelegramTextLayout.Cutouts = .init(), alignment: LoomTextAlignment = .leading,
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
        let plain = LoomCoreTextBackend.Label(string, font: font, color: color.cgColor)
        guard let quoted = quotedParagraph() else { return Paragraph(quoted: nil, embedded: [], plain: plain, spans: self) }
        let embedded = quoted.emojis.map { emoji -> Any in
            Int(emoji.id).flatMap { emojis.indices.contains($0) ? emojis[$0].sticker : nil } ?? NSNull()
        }
        return Paragraph(quoted: quoted, embedded: embedded, plain: plain, spans: self)
    }

    public init(preview: ChatListPreviewText, color: PlatformColor? = nil, keepsFaces: Bool = true) {
        let font = LoomFont.normal(.text)
        let length = preview.length
        let source = preview.text as NSString
        var styled = StyleMarks()
        var icons: [(Range<Int>, Int32)] = []
        var emojis: [Emoji] = []
        var inks: [String: PlatformColor] = [:]
        for mark in preview.marks {
            let lower = max(0, min(mark.location, length))
            let (end, overflow) = mark.location.addingReportingOverflow(max(0, mark.length))
            let offsets = lower..<(overflow ? length : max(lower, min(end, length)))
            guard !offsets.isEmpty else { continue }
            let range = NSRange(offsets)
            switch mark.style {
            case .peer where color == nil:
                inks["peer"] = theme.chatList.peerTextColor
                styled.add(offsets, ink: "peer")
            case .draft where color == nil:
                inks["draft"] = theme.colors.redUI
                styled.add(offsets, ink: "draft")
            case .italic where keepsFaces:
                styled.add(offsets, flags: 128)
            case .mono where keepsFaces:
                styled.add(offsets, flags: 192)
            case .strike:
                styled.add(offsets, flags: 4)
            case let .emoji(fileId, original, file):
                let index = emojis.count
                emojis.append(Emoji(range: range, fileId: fileId, file: file, text: original))
                styled.add(offsets, emoji: Int32(index))
            case let .icon(name):
                let file = Self.iconFile(name, color: theme.chatList.grayTextColor)
                let index = emojis.count
                emojis.append(Emoji(range: range, fileId: file.fileId.id, file: file, text: source.substring(with: range)))
                icons.append((offsets, Int32(index)))
            case .service, .peer, .draft, .italic, .mono:
                continue
            }
        }
        for (offsets, index) in icons { styled.add(offsets, flags: 32, emoji: index) }
        let runs = styled.runs()
        let faces = LoomCoreTextBackend.NativeFaces(bold: font, italic: .italic(.text), boldItalic: font, mono: .code(.text), inks: inks.mapValues(\.cgColor))
        self.init(runs.isEmpty ? LoomParsedSpans(plain: preview.text) : LoomParsedSpans(LoomRichText(string: preview.text, runs: runs)),
                  color: color ?? theme.chatList.grayTextColor, font: font, faces: faces)
        self.emojis = emojis
    }

    private static func iconFile(_ name: String, color: PlatformColor) -> TelegramMediaFile {
        TelegramMediaFile(fileId: .init(namespace: 0, id: arc4random64()), partialReference: nil,
                          resource: LocalBundleResource(name: name, ext: "", color: color, resize: false), previewRepresentations: [],
                          videoThumbnails: [], immediateThumbnailData: nil, mimeType: "bundle/jpeg", size: nil, attributes: [],
                          alternativeRepresentations: [])
    }

    public static func icon(_ name: String, color: PlatformColor, font: LoomFont) -> ChatTextSpans {
        embedded(iconFile(name, color: color), color: color, font: font)
    }

    public func replacingFirst(_ symbol: String, with replacement: ChatTextSpans) -> ChatTextSpans {
        let text = string as NSString
        let range = text.range(of: symbol)
        guard range.location != NSNotFound else { return self }
        let tail = NSMaxRange(range)
        return slice(NSRange(location: 0, length: range.location)).appending(replacement).appending(slice(NSRange(location: tail, length: text.length - tail)))
    }

    public static func embedded(_ file: TelegramMediaFile, color: PlatformColor, font: LoomFont, tint: PlatformColor? = nil) -> ChatTextSpans {
        customEmoji(file.fileId.id, file: file, color: color, font: font, tint: tint, spoken: file.currencySpokenText)
    }

    public static func customEmoji(_ fileId: Int64, file: TelegramMediaFile? = nil, color: PlatformColor, font: LoomFont, tint: PlatformColor? = nil, spoken: String? = nil,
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
        let (end, removals) = string.previewCut(lines: lines, emojis: emojis.map(\.range))
        return (end < string.utf16.count ? slice(NSRange(0..<end)) : self).deleting(removals)
    }

    public func deleting(_ removed: [NSRange]) -> ChatTextSpans {
        var ranges: [NSRange] = []
        _ = remapped(to: string) { ranges.append($0); return nil }
        guard let edited = PreviewEdits.delete(string, removed, ranges: ranges) else { return self }
        var moved = edited.ranges.makeIterator()
        return remapped(to: edited.text) { _ in moved.next() ?? nil }
    }

    public func overlaying(links detected: [(range: NSRange, value: Any)], color linkColor: PlatformColor) -> ChatTextSpans? {
        let length = (string as NSString).length
        let added = detected.filter { $0.range.location >= 0 && $0.range.length > 0 && NSMaxRange($0.range) <= length }
        guard !added.isEmpty else { return self }
        let source = spans.rich.runs, token = "detectedLink"
        var input = [Int32(source.count), Int32(links.count)]
        input.reserveCapacity(2 + 3 * source.count + 2 * (links.count + added.count))
        func encode(_ range: NSRange) { input.append(Int32(clamping: range.location)); input.append(Int32(clamping: NSMaxRange(range))) }
        for run in source { encode(run.range); input.append(run.emoji != nil ? 2 : (run.isPlain ? 0 : 1)) }
        for link in links { encode(link.range) }
        for link in added { encode(link.range) }
        var output = [Int32](repeating: 0, count: 7 + 8 * (source.count + added.count) + 3 * (links.count + 2 * added.count))
        while telegram_link_overlay(UInt64(length), input, input.count * 4, &output, output.count * 4) != TELEGRAM_RUST_DONE {
            guard Int(output[0]) > output.count else { return nil }
            output = [Int32](repeating: 0, count: Int(output[0]))
        }
        let runs = (0 ..< Int(output[1])).map { i in
            let at = 3 + 4 * i, lower = Int(output[at]), upper = Int(output[at + 1]), index = Int(output[at + 2])
            var run = index >= 0 ? source[index] : LoomRun(location: lower, length: upper - lower)
            run.location = lower; run.length = upper - lower
            if output[at + 3] != 0 { run.color = .token(token) }
            return run
        }
        let base = faces ?? LoomCoreTextBackend.NativeFaces(bold: font, italic: font, boldItalic: font, mono: font)
        var inks = base.inks; inks[token] = linkColor.cgColor
        var result = self
        result.spans = LoomParsedSpans(LoomRichText(string: string, runs: runs))
        result.faces = .init(bold: base.bold, italic: base.italic, boldItalic: base.boldItalic, mono: base.mono, inks: inks, named: base.named)
        let offset = 3 + 4 * Int(output[1])
        result.links = (0 ..< Int(output[2])).map { i in
            let at = offset + 3 * i, index = Int(output[at + 2])
            return Link(range: NSRange(location: Int(output[at]), length: Int(output[at + 1] - output[at])),
                        value: index < links.count ? links[index].value : added[index - links.count].value)
        }
        return result
    }

    public static func loomWeight(_ font: LoomFont) -> String {
        let weight = font.weight.rawValue
        if weight >= LoomFontWeight.bold.rawValue - 0.01 { return "bold" }
        if weight >= LoomFontWeight.semibold.rawValue - 0.01 { return "semibold" }
        if weight >= LoomFontWeight.medium.rawValue - 0.01 { return "medium" }
        return "regular"
    }

    public static func loomColor(_ color: PlatformColor) -> String {
        color.loomSRGBHex(uppercase: false)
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
        for run in runs {
            guard run.background == nil, run.image == nil, run.quote == nil, !run.badge, !run.block, run.link == nil,
                  run.size == nil, run.kern == nil, !run.rounded else { return nil }
            if let name = run.fontName, faces?.named[name] == nil { return nil }
            if run.color != nil, ink(of: run) == nil { return nil }
        }
        let placed = emojis.filter { NSMaxRange($0.range) <= length }
        guard length <= Int(UInt32.max), runs.count <= Int(UInt32.max), placed.count <= Int(UInt32.max) else { return nil }
        var layers: [UInt32] = []
        func add(_ range: NSRange, _ kind: UInt32, _ key: UInt32 = 0) {
            layers += [UInt32(min(max(0, range.location), length)), UInt32(min(max(0, NSMaxRange(range)), length)), kind, key]
        }
        for (i, run) in runs.enumerated() { add(run.range, runs.count == 1 && run.isPlain ? 0 : 1, UInt32(i + 1)) }
        for mark in marks { if case .strikethrough = mark.mark { add(mark.range, 2) } }
        for range in spoilerRanges { add(range, 3) }
        for (i, emoji) in placed.enumerated() { add(emoji.range, 4, UInt32(i + 1)) }
        var pieces = [UInt32](repeating: 0, count: 1 + (layers.count / 2 + 1) * 5)
        guard telegram_text_preview_pieces(UInt64(length), layers, layers.count * 4, &pieces, pieces.count * 4) == TELEGRAM_RUST_DONE else { return nil }
        let source = string as NSString
        var out: [[String: Value]] = []
        var merges = false
        for offset in stride(from: 1, to: 1 + Int(pieces[0]) * 5, by: 5) {
            let (lower, upper, r, e, flags) = (Int(pieces[offset]), Int(pieces[offset + 1]), Int(pieces[offset + 2]), Int(pieces[offset + 3]), pieces[offset + 4])
            let (run, emoji) = (r == 0 ? nil : runs[r - 1], e == 0 ? nil : placed[e - 1])
            let face = run.flatMap(face(of:)) ?? font
            let ink: PlatformColor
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
            if face.isItalic { span["italic"] = .bool(true) }
            if face.isMonospaced { span["mono"] = .bool(true) }
            if (run?.strike == true && run?.emoji == nil) || flags & 1 != 0 { span["strike"] = .bool(true) }
            if run?.underline == true { span["underline"] = .bool(true) }
            if flags & 2 != 0 { span["spoiler"] = .bool(true) }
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
