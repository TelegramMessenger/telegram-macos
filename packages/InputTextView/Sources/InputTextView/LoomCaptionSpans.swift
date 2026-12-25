import CaptionText
import ChatModeTypes
import InputDataUI
import LoomCore
import InlineStickerLayer
import InputView
import PlatformServices; import FoundationUtils
import LottiePlayer
import LoomUI
import Postbox
import Strings
import TelegramTheme
import TelegramCore

extension LoomCaptionSpans {
    public struct Colors {
        public let text: PlatformColor
        public let link: PlatformColor
        public let code: PlatformColor
        public let quote: (Bool) -> TextViewBlockQuoteData
        public let underlineLinks: Bool
        public let pre: PlatformColor
        public let codeBlock: (String?) -> TextViewBlockQuoteData

        public init(text: PlatformColor, link: PlatformColor, code: PlatformColor, quote: @escaping (Bool) -> TextViewBlockQuoteData, underlineLinks: Bool,
                    pre: PlatformColor = theme.colors.monospacedPre, codeBlock: @escaping (String?) -> TextViewBlockQuoteData = LoomCaptionSpans.plainCodeBlock) {
            self.text = text
            self.link = link
            self.code = code
            self.quote = quote
            self.underlineLinks = underlineLinks
            self.pre = pre
            self.codeBlock = codeBlock
        }
    }

    private static let renderer = LoomDocumentEvaluator(id: "input.caption.spans",
        document: try? LoomScreenSource.bundled(id: "input.caption.spans", bundle: .module).bundledDocument(), trust: .app)

    public init(text: String, entities: [MessageTextEntity], fontSize: CGFloat, colors: Colors, associatedMedia: [MediaId: Media] = [:],
                emojiPlayPolicy: LottiePlayPolicy? = nil, link resolve: (MessageTextEntityType, String) -> Any?) {
        let resolved = resolveFormattedDateEntities(text.normalizedMarkOrder, entities: entities)
        let source = resolved.text as NSString
        let items = concatMessageAttributes(resolved.entities).sorted { $0.range.lowerBound > $1.range.lowerBound }
        var formats: [(range: NSRange, format: Format)] = []
        var styled: [MessageTextEntity] = []
        var custom: [Value] = []
        let displayed = NSMutableString(string: resolved.text)
        var replacements: [NSRange] = []
        for item in items.reversed() {
            guard case .CustomEmoji = item.type, item.range.lowerBound >= (replacements.last.map(NSMaxRange) ?? 0),
                  item.range.upperBound <= source.length, !item.range.isEmpty else { continue }
            replacements.append(NSRange(item.range))
        }
        let placeholder = "🤡"
        for range in replacements.reversed() { displayed.replaceExactly(in: range, with: placeholder) }
        func mapped(_ offset: Int) -> Int {
            var result = min(max(0, offset), source.length)
            for range in replacements where range.location < offset {
                result += offset < NSMaxRange(range) ? range.location - offset : placeholder.utf16.count - range.length
            }
            return result
        }
        for item in items {
            let lower = mapped(item.range.lowerBound), upper = mapped(item.range.upperBound)
            guard lower < upper else { continue }
            let range = NSRange(location: lower, length: upper - lower)
            func original() -> String {
                let start = max(0, item.range.lowerBound)
                return source.substring(with: NSRange(start ..< min(item.range.upperBound, source.length)))
            }
            switch item.type {
            case .Bold: formats.append((range, .bold))
            case .Italic: formats.append((range, .italic))
            case .Strikethrough: formats.append((range, .strikethrough))
            case .Underline: formats.append((range, .underline))
            case .Spoiler: formats.append((range, .spoiler))
            case let .Pre(language):
                formats.append((range, .quote(colors.codeBlock(language))))
                formats.append((range, .codeLanguage(language ?? "")))
                formats.append((range, .monospace))
            case let .BlockQuote(collapsable): formats.append((range, .quote(colors.quote(collapsable))))
            case let .CustomEmoji(_, fileId):
                guard replacements.contains(NSRange(item.range)) else { continue }
                let file = associatedMedia[MediaId(namespace: Namespaces.Media.CloudFile, id: fileId)] as? TelegramMediaFile
                let emoji = original()
                formats.append((range, .customEmoji(TextInputTextCustomEmojiAttribute(fileId: fileId, file: nil, emoji: emoji))))
                formats.append((range, .embedded(InlineStickerItem(source: .attribute(.init(fileId: fileId, file: file, emoji: emoji)), playPolicy: emojiPlayPolicy))))
            case let .FormattedDate(format, date):
                let data = resolve(item.type, original()) as? TextViewFormattedDateData ?? TextViewFormattedDateData(text: original(), date: date, isRelative: format == .relative)
                formats.append((range, .formattedDate(data)))
            case .Url, .Email, .Mention, .Hashtag, .TextUrl, .TextMention, .BotCommand, .BankCard, .PhoneNumber, .Code, .TonAddress, .Custom:
                if case let .TextUrl(url) = item.type { formats.append((range, .textUrl(url))) }
                if case let .TextMention(peer) = item.type { formats.append((range, .textMention(ChatTextInputTextMentionAttribute(peerId: peer)))) }
                if case .Code = item.type { formats.append((range, .monospace)) }
                if let link = resolve(item.type, original()) {
                    formats.append((range, .link(link)))
                    if colors.underlineLinks, Self.underlines(item.type) { formats.append((range, .linkUnderline)) }
                    if case .Custom = item.type {
                        custom.append(.record(["type": .string("custom"), "offset": .int(lower), "length": .int(range.length)]))
                    }
                } else if item.type != .Code && item.type != .TonAddress { continue }
            case .Unknown: continue
            }
            styled.append(MessageTextEntity(range: lower ..< upper, type: item.type))
        }
        let marks = (LoomInputRichText.displayRecords(styled).asList ?? []) + custom
        let runs = marks.isEmpty ? nil : Self.renderer.value("render", [.string(displayed as String), .list(marks)], slot: "runs")?.asList
        let spans: [LoomCoreTextBackend.Label.Span] = runs?.compactMap { run in
            guard case let .record(fields) = run, let text = fields["text"]?.asString else { return nil }
            let font: LoomFont
            switch fields["face"]?.asString {
            case "boldItalic": font = .boldItalic(fontSize)
            case "bold": font = .bold(fontSize)
            case "italic": font = .italic(fontSize)
            case "code": font = .code(fontSize)
            default: font = .normal(fontSize)
            }
            let ink: PlatformColor
            switch fields["color"]?.asString {
            case "monospacedCode": ink = colors.code
            case "monospacedPre": ink = colors.pre
            case "link": ink = colors.link
            default: ink = colors.text
            }
            return .init(text, font: font, color: ink.cgColor)
        } ?? [.init(displayed as String, font: .normal(fontSize), color: colors.text.cgColor)]
        self.init(spans: spans, formats: formats)
    }

    private static func underlines(_ type: MessageTextEntityType) -> Bool {
        switch type {
        case .Url, .Email, .Mention, .Hashtag, .TextUrl, .TextMention: return true
        default: return false
        }
    }

}

extension LoomCaptionSpans {
    public var attributed: NSMutableAttributedString {
        let text = NSMutableAttributedString(attributedString: LoomCoreTextBackend.Label(spans: spans, color: nil).bridged)
        for (range, format) in formats where NSMaxRange(range) <= text.length {
            switch format {
            case .bold: text.addAttribute(TextInputAttributes.bold, value: true as NSNumber, range: range)
            case .italic: text.addAttribute(TextInputAttributes.italic, value: true as NSNumber, range: range)
            case .monospace: text.addAttribute(TextInputAttributes.monospace, value: true as NSNumber, range: range)
            case .strikethrough:
                text.addAttribute(.strikethroughStyle, value: true, range: range)
                text.addAttribute(TextInputAttributes.strikethrough, value: true as NSNumber, range: range)
            case .underline:
                text.addAttribute(.underlineStyle, value: true, range: range)
                text.addAttribute(TextInputAttributes.underline, value: true as NSNumber, range: range)
            case .linkUnderline: text.addAttribute(.underlineStyle, value: true, range: range)
            case .spoiler: text.addAttribute(TextInputAttributes.spoiler, value: true as NSNumber, range: range)
            case let .textUrl(url): text.addAttribute(TextInputAttributes.textUrl, value: comparableValue(TextInputTextUrlAttribute(url: url)), range: range)
            case let .textMention(mention): text.addAttribute(TextInputAttributes.textMention, value: mention, range: range)
            case let .quote(data): text.addAttribute(TextInputAttributes.quote, value: data, range: range)
            case let .customEmoji(emoji): text.addAttribute(TextInputAttributes.customEmoji, value: emoji, range: range)
            case let .embedded(item): text.addAttribute(TextInputAttributes.embedded, value: item, range: range)
            case let .link(value): text.addAttribute(.link, value: value, range: range)
            case let .formattedDate(data): text.addAttribute(TextInputAttributes.formattedDate, value: data, range: range)
            case let .codeLanguage(language): text.addAttribute(TextInputAttributes.code, value: language, range: range)
            }
        }
        return text
    }
}

extension LoomCaptionSpans {
    public static var plainCodeBlock: (String?) -> TextViewBlockQuoteData {
        { language in
            let title = language.flatMap { $0.isEmpty ? nil : $0 } ?? L.context.copy.lowercased()
            let color = theme.chat.bubble(false, false).activity
            let header = LoomCoreTextBackend.LabelLayout(.init(title.prefixWithDots(15), font: .medium(.text), color: color.cgColor))
            return TextViewBlockQuoteData(id: Int.random(in: 0 ..< .max), colors: .init(main: color.cgColor, secondary: nil, tertiary: theme.colors.isDark ? .black : color.cgColor),
                                          isCode: true, space: 4, header: header)
        }
    }
}
