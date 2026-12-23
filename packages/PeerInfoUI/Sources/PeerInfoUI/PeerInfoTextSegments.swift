import ChatModeTypes
import InlineStickerLayer
import Foundation; import InputTextView
import PlatformServices; import FoundationUtils
import InputView
import LoomCore; import LoomUI
import TelegramUtils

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
    var codeLanguage: String?

    fileprivate func continues(_ other: PeerInfoTextSegment) -> Bool {
        font == other.font && color == other.color && strike == other.strike && underline == other.underline && spoiler == other.spoiler
            && monospace == other.monospace && sticker === other.sticker && quote === other.quote && codeLanguage == other.codeLanguage
            && Self.same(link, other.link)
    }

    private static func same(_ a: Any?, _ b: Any?) -> Bool {
        switch (a, b) {
        case (nil, nil): return true
        case let (a?, b?): return (a as AnyObject) === (b as AnyObject)
        default: return false
        }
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
        var value = message
        if let message {
            for marker in LoomCaptionSpans.boldMarkers(message.string as NSString).reversed() {
                value = value?.deleting(marker)
            }
        }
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
        if let message { return message.copy(range, trims: false, linkURL: { LinkHooks.shared.copiedLinkURL($0) }) }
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
        return text.spans(color: .clear).copy(range, trims: false, linkURL: { LinkHooks.shared.copiedLinkURL($0) })
    }

    static func segments(_ caption: LoomCaptionSpans) -> [PeerInfoTextSegment] {
        var bounds: [(start: Int, span: LoomCoreTextBackend.Label.Span)] = []
        var length = 0
        for span in caption.spans where !span.text.isEmpty {
            bounds.append((length, span))
            length += span.text.utf16.count
        }
        var cuts = Set(bounds.map(\.start))
        cuts.insert(length)
        for (range, _) in caption.formats where range.location != NSNotFound {
            cuts.insert(max(0, min(length, range.location)))
            cuts.insert(max(0, min(length, NSMaxRange(range))))
        }
        let points = cuts.sorted()
        var result: [PeerInfoTextSegment] = []
        var index = 0
        for (lower, upper) in zip(points, points.dropFirst()) where lower < upper {
            while index + 1 < bounds.count && bounds[index + 1].start <= lower { index += 1 }
            let owner = bounds[index]
            let units = Array(owner.span.text.utf16)
            let text = String(decoding: units[(lower - owner.start) ..< (upper - owner.start)], as: UTF16.self)
            var segment = PeerInfoTextSegment(text: text, font: owner.span.font, color: owner.span.color.map { PlatformColor($0) }, link: owner.span.linkValue ?? owner.span.link)
            segment.strike = owner.span.strikethrough || (owner.span.strikeStyle ?? 0) != 0
            segment.underline = owner.span.underline || (owner.span.underlineStyle ?? 0) != 0
            for (range, format) in caption.formats where range.location <= lower && upper <= NSMaxRange(range) {
                switch format {
                case .strikethrough: segment.strike = true
                case .underline, .linkUnderline: segment.underline = true
                case .spoiler: segment.spoiler = true
                case .monospace: segment.monospace = true
                case let .embedded(item): segment.sticker = item
                case let .quote(data): segment.quote = data
                case let .codeLanguage(language): segment.codeLanguage = language
                case let .link(value): segment.link = value
                case let .formattedDate(data): segment.link = data
                case .bold, .italic, .textUrl, .textMention, .customEmoji: break
                }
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
