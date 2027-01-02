import ChatCore; import ChatModeTypes
import InlineText
import Foundation; import InputTextView
import PlatformServices; import FoundationUtils
import InputView
import LoomCore; import LoomUI
import TelegramUtils
import TelegramRust

struct PeerInfoTextSegment {
    var text: String
    var font: LoomFont?
    var color: PlatformColor?
    var link: Any?
    var strike = false
    var underline = false
    var spoiler = false
    var monospace = false
    var sticker: InlineStickerItem?
    var quote: TextViewBlockQuoteData?
    var codeBlock: (index: Int, language: String)?

    fileprivate func continues(_ other: PeerInfoTextSegment) -> Bool {
        font == other.font && color == other.color && strike == other.strike && underline == other.underline && spoiler == other.spoiler
            && monospace == other.monospace && sticker === other.sticker && quote === other.quote && codeBlock?.index == other.codeBlock?.index
            && link.map { $0 as AnyObject } === other.link.map { $0 as AnyObject }
    }
}

struct PeerInfoRowText {
    let caption: LoomCaptionSpans
    private let message: ChatTextSpans?

    init(_ caption: LoomCaptionSpans, message: ChatTextSpans? = nil) {
        self.caption = caption
        self.message = message
    }

    init(plain text: String, font: LoomFont, color: PlatformColor, links: [(range: NSRange, value: Any)], linkColor: PlatformColor) {
        var spans = LoomCoreTextBackend.Label.SpanText(text, font: font, color: color.cgColor)
        var formats: [(range: NSRange, format: LoomCaptionSpans.Format)] = []
        for link in links where link.range.location != NSNotFound && NSMaxRange(link.range) <= spans.length {
            spans.update(link.range) { $0.color = linkColor.cgColor }
            formats.append((link.range, .link(link.value)))
        }
        self.init(LoomCaptionSpans(spans: spans.spans, formats: formats))
    }

    init(spans: [LoomCoreTextBackend.Label.Span]) {
        var formats: [(range: NSRange, format: LoomCaptionSpans.Format)] = []
        var location = 0
        let stripped = spans.map { span -> LoomCoreTextBackend.Label.Span in
            let length = span.text.utf16.count
            defer { location += length }
            guard let value = span.linkValue ?? span.link else { return span }
            formats.append((NSRange(location: location, length: length), .link(value)))
            var plain = span
            plain.linkValue = nil
            plain.link = nil
            return plain
        }
        self.init(LoomCaptionSpans(spans: stripped, formats: formats))
    }

    var content: LoomCaptionContent { LoomCaptionContent(caption) }
    var string: String { message?.string ?? caption.spans.map(\.text).joined() }
    var isEmpty: Bool { string.isEmpty }
    var segments: [PeerInfoTextSegment] { Self.segments(caption) }

    func emphasized(_ font: LoomFont) -> PeerInfoRowText {
        guard string.contains("**") else { return self }
        let value = message.map { $0.deleting(LoomCaptionSpans.boldMarkers($0.string as NSString)) }
        return PeerInfoRowText(LoomCaptionSpans.emphasized(caption, font: font), message: value)
    }

    func recolored(_ color: PlatformColor, links: PlatformColor? = nil) -> PeerInfoRowText {
        var text = LoomCoreTextBackend.Label.SpanText(caption.spans)
        text.updateAll { $0.color = color.cgColor }
        if let links {
            for (range, format) in caption.formats {
                if case let .link(link) = format, !(link is TextViewFormattedDateData) { text.update(range) { $0.color = links.cgColor } }
            }
        }
        return PeerInfoRowText(LoomCaptionSpans(spans: text.spans, formats: caption.formats), message: message)
    }

    func selection(_ range: NSRange) -> ChatTextCopy? {
        if let message { return message.copy(range, trims: false, linkURL: { ($0 as? inAppLink)?.copied }) }
        let text = ChatTextComposer()
        for segment in segments {
            let start = text.length
            if let sticker = segment.sticker {
                text.append(.sticker(sticker, text: segment.text))
            } else {
                text.append(string: segment.text)
            }
            if let link = segment.link {
                text.add(link: link, for: NSRange(location: start, length: text.length - start), color: nil)
            }
        }
        return text.spans(color: .clear).copy(range, trims: false, linkURL: { ($0 as? inAppLink)?.copied })
    }

    static func segments(_ caption: LoomCaptionSpans) -> [PeerInfoTextSegment] {
        var layers: [SIMD4<UInt32>] = []
        layers.reserveCapacity(caption.spans.count + caption.formats.count)
        var length = 0
        for (i, span) in caption.spans.enumerated() where !span.text.isEmpty {
            let count = span.text.utf16.count
            guard length <= Int(UInt32.max) - count, i < Int(UInt32.max) else { return [] }
            layers.append(SIMD4(UInt32(length), UInt32(length + count), 1, UInt32(i + 1)))
            length += count
        }
        guard length > 0, caption.formats.count <= Int(UInt32.max) else { return [] }
        for (i, entry) in caption.formats.enumerated() where entry.range.location != NSNotFound {
            let kind: UInt32
            switch entry.format {
            case .strikethrough: kind = 2
            case .underline, .linkUnderline: kind = 3
            case .spoiler: kind = 4
            case .monospace: kind = 5
            case .link, .formattedDate: kind = 6
            case .embedded: kind = 7
            case .quote: kind = 8
            case .codeLanguage: kind = 9
            case .bold, .italic, .textUrl, .textMention, .customEmoji: kind = 0
            }
            layers.append(SIMD4(UInt32(max(0, min(length, entry.range.location))), UInt32(max(0, min(length, NSMaxRange(entry.range)))), kind, UInt32(i + 1)))
        }
        var pieces = [UInt32](repeating: 0, count: 1 + (layers.count * 2 + 1) * 8)
        guard telegram_profile_text_pieces(UInt64(length), layers, layers.count * 16, &pieces, pieces.count * 4) == TELEGRAM_RUST_DONE else { return [] }
        func format(_ key: UInt32) -> LoomCaptionSpans.Format? { key == 0 ? nil : caption.formats[Int(key) - 1].format }
        var result: [PeerInfoTextSegment] = []
        var blockIndex = -1
        var previous = 0, start = 0, units: [UInt16] = []
        for offset in stride(from: 1, to: 1 + Int(pieces[0]) * 8, by: 8) {
            let (lower, upper, index, flags) = (Int(pieces[offset]), Int(pieces[offset + 1]), Int(pieces[offset + 2]), pieces[offset + 3])
            let owner = caption.spans[index - 1]
            if previous != index { previous = index; start = lower; units = Array(owner.text.utf16) }
            var segment = PeerInfoTextSegment(text: String(decoding: units[(lower - start)..<(upper - start)], as: UTF16.self),
                font: owner.font, color: owner.color.map { PlatformColor($0) }, link: owner.linkValue ?? owner.link,
                strike: owner.strikethrough || (owner.strikeStyle ?? 0) != 0 || flags & 1 != 0,
                underline: owner.underline || (owner.underlineStyle ?? 0) != 0 || flags & 2 != 0,
                spoiler: flags & 4 != 0, monospace: flags & 8 != 0)
            if case let .link(value)? = format(pieces[offset + 4]) { segment.link = value } else if case let .formattedDate(data)? = format(pieces[offset + 4]) { segment.link = data }
            if case let .embedded(item)? = format(pieces[offset + 5]) { segment.sticker = item as? InlineStickerItem }
            if case let .quote(data)? = format(pieces[offset + 6]) { segment.quote = data }
            if case let .codeLanguage(language)? = format(pieces[offset + 7]) {
                if result.last?.codeBlock?.language != language { blockIndex += 1 }
                segment.codeBlock = (blockIndex, language)
            }
            if let last = result.last, last.continues(segment) {
                result[result.count - 1].text += segment.text
            } else {
                result.append(segment)
            }
        }
        return result
    }
}
