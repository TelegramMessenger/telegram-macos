import Cocoa
import Colors
import LoomCore
import LoomTelegram
import LoomUI
import TelegramCore
import InstantPageRendering

struct InstantPageInlineDocument {
    let value: Value
    let links: [String: String]

    static func make(page: InstantPage, theme: InstantPageTheme) -> InstantPageInlineDocument? {
        var builder = Builder()
        guard let blocks = builder.blocks(page.blocks) else { return nil }
        let value: Value = .record([
            "rtl": .bool(page.rtl),
            "colors": colors(theme),
            "fonts": fonts(theme),
            "blocks": .list(blocks),
        ])
        return InstantPageInlineDocument(value: value, links: builder.links)
    }

    private static func hex(_ color: NSColor) -> Value {
        .string(LoomColorHex.clampedSRGB(color.srgba, omittingOpaqueAlpha: true))
    }

    private static func colors(_ theme: InstantPageTheme) -> Value {
        let paragraph = theme.textCategories.paragraph.color
        return .record([
            "background": hex(theme.pageBackgroundColor),
            "text": hex(paragraph),
            "secondary": hex(theme.textCategories.caption.color),
            "link": hex(theme.linkColor),
            "linkBackground": hex(theme.linkHighlightColor),
            "marker": hex(theme.markerColor),
            "accent": hex(theme.quoteAccentColor),
            "separator": hex(theme.separatorColor),
            "border": hex(theme.tableBorderColor),
            "tableHeader": hex(theme.tableHeaderColor),
            "panel": hex(theme.panelBackgroundColor),
            "panelPrimary": hex(theme.panelPrimaryColor),
            "panelAccent": hex(theme.panelAccentColor),
            "checkboxForeground": hex(theme.checkboxForeground),
            "checklistBorder": hex(theme.checklistBorderColor),
        ])
    }

    private static func font(_ attributes: InstantPageTextAttributes, size: CGFloat? = nil, factor: CGFloat? = nil, color: NSColor? = nil) -> Value {
        let size = size ?? attributes.font.size
        let serif = attributes.font.style == .serif
        let metrics: NSFont = serif ? (NSFont(name: "Georgia", size: size) ?? .systemFont(ofSize: size)) : .systemFont(ofSize: size)
        let weight: String
        switch attributes.font.weight {
        case .regular: weight = "regular"
        case .medium: weight = "medium"
        case .semibold: weight = "semibold"
        }
        return .record([
            "size": .double(Double(size)),
            "factor": .double(Double(factor ?? attributes.font.lineSpacingFactor)),
            "weight": .string(weight),
            "serif": .bool(serif),
            "ascender": .double(Double(metrics.ascender)),
            "descender": .double(Double(metrics.descender)),
            "capHeight": .double(Double(metrics.capHeight)),
            "xHeight": .double(Double(metrics.xHeight)),
            "color": hex(color ?? attributes.color),
        ])
    }

    private static func fonts(_ theme: InstantPageTheme) -> Value {
        let categories = theme.textCategories
        var result: [String: Value] = [
            "kicker": font(categories.kicker),
            "header": font(categories.header),
            "subheader": font(categories.subheader),
            "paragraph": font(categories.paragraph),
            "caption": font(categories.caption),
            "table": font(categories.table),
            "pullQuote": font(categories.paragraph, size: 15, factor: 1),
        ]
        for level in 3 ... 6 {
            result["h\(level)"] = font(theme.headingTextAttributes(level: Int32(level), link: false))
        }
        let mono = NSFont(name: "Menlo", size: categories.paragraph.font.size) ?? .loomMonospaced(ofSize: categories.paragraph.font.size, weight: .regular)
        result["mono"] = .record([
            "size": .double(Double(categories.paragraph.font.size)),
            "factor": .double(Double(categories.paragraph.font.lineSpacingFactor)),
            "weight": .string("regular"),
            "serif": .bool(false),
            "ascender": .double(Double(mono.ascender)),
            "descender": .double(Double(mono.descender)),
            "capHeight": .double(Double(mono.capHeight)),
            "xHeight": .double(Double(mono.xHeight)),
            "color": hex(categories.paragraph.color),
        ])
        return .record(result)
    }

    private struct Builder {
        var links: [String: String] = [:]
        var counter = 0
        var detailsCounter = 0
        var insideDetails = false

        mutating func nextId(_ prefix: String) -> String {
            counter += 1
            return "\(prefix)\(counter)"
        }

        mutating func blocks(_ blocks: [InstantPageBlock]) -> [Value]? {
            var result: [Value] = []
            for block in blocks {
                guard let value = self.block(block) else { return nil }
                result.append(value)
            }
            return result
        }

        mutating func text(_ kind: String, _ style: String, _ text: RichText) -> Value? {
            guard let spans = spans(text) else { return nil }
            return .record(["kind": .string("text"), "type": .string(kind), "style": .string(style), "id": .string(nextId("t")), "spans": .list(spans)])
        }

        mutating func block(_ block: InstantPageBlock) -> Value? {
            switch block {
            case let .title(text), let .header(text):
                return self.text("header", "header", text)
            case let .subtitle(text), let .subheader(text):
                return self.text("subheader", "subheader", text)
            case let .kicker(text):
                return self.text("kicker", "kicker", text)
            case let .footer(text):
                return self.text("footer", "caption", text)
            case let .paragraph(text):
                return self.text("paragraph", "paragraph", text)
            case let .heading(text, level):
                let clamped = max(1, min(6, Int(level)))
                let style = clamped == 1 ? "header" : (clamped == 2 ? "subheader" : "h\(clamped)")
                return self.text("heading", style, text)
            case .divider:
                return .record(["kind": .string("divider"), "type": .string("divider"), "id": .string(nextId("d"))])
            case let .anchor(name):
                return .record(["kind": .string("anchor"), "type": .string("anchor"), "id": .string(nextId("a")), "name": .string(name)])
            case let .list(items, ordered):
                return list(items, ordered: ordered)
            case let .preformatted(text, language):
                let id = nextId("c")
                guard let spans = spans(text) else { return nil }
                return .record(["kind": .string("code"), "type": .string("preformatted"), "id": .string(id), "spans": .list(spans),
                                "language": .string(language?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")])
            case let .blockQuote(blocks, caption, collapsed):
                var paragraphs: [Value] = []
                for child in blocks {
                    guard case let .paragraph(text) = child, let spans = spans(text) else { return nil }
                    paragraphs.append(.list(spans))
                }
                guard let captionSpans = spans(caption) else { return nil }
                var record: [String: Value] = ["kind": .string("quote"), "type": .string("blockQuote"), "id": .string(nextId("q")),
                                               "paragraphs": .list(paragraphs), "caption": .list(captionSpans),
                                               "rtl": .bool(containsRTL(blocks.map { block -> String in
                                                   if case let .paragraph(text) = block { return text.plainText }
                                                   return ""
                                               }.joined()))]
                if collapsed == true {
                    record["collapsible"] = .bool(true)
                    record["detailsIndex"] = .int(detailsCounter)
                    detailsCounter += 1
                }
                return .record(record)
            case let .pullQuote(text, caption):
                guard let textSpans = spans(text), let captionSpans = spans(caption) else { return nil }
                return .record(["kind": .string("pullQuote"), "type": .string("pullQuote"), "id": .string(nextId("p")),
                                "spans": .list(textSpans), "caption": .list(captionSpans)])
            case let .details(title, blocks, expanded):
                guard !insideDetails else { return nil }
                let index = detailsCounter
                detailsCounter += 1
                insideDetails = true
                defer { insideDetails = false }
                guard let titleSpans = spans(title), let body = self.blocks(blocks) else { return nil }
                return .record(["kind": .string("details"), "type": .string("details"), "id": .string(nextId("x")),
                                "spans": .list(titleSpans), "blocks": .list(body), "expanded": .bool(expanded),
                                "detailsIndex": .int(index)])
            default:
                return nil
            }
        }

        mutating func list(_ items: [InstantPageListItem], ordered: Bool) -> Value? {
            var values: [Value] = []
            let explicit = items.map { item -> String? in
                switch item {
                case let .text(_, number, _), let .blocks(_, number, _): return number?.isEmpty == false ? number : nil
                case .unknown: return nil
                }
            }
            let hasExplicit = explicit.contains { $0 != nil }
            for (index, item) in items.enumerated() {
                guard case let .text(text, _, checked) = item, let spans = spans(text) else { return nil }
                var record: [String: Value] = ["spans": .list(spans), "id": .string(nextId("li"))]
                if let checked {
                    record["checked"] = .bool(checked)
                }
                if ordered {
                    record["number"] = .string(hasExplicit ? (explicit[index].map { "\($0)." } ?? " ") : "\(index + 1).")
                }
                values.append(.record(record))
            }
            return .record(["kind": .string("list"), "type": .string("list"), "id": .string(nextId("l")),
                            "ordered": .bool(ordered), "items": .list(values)])
        }

        mutating func spans(_ text: RichText) -> [Value]? {
            var runs: [[String: Value]] = []
            var supported = true
            func append(_ string: String, _ style: [String: Value]) {
                guard !string.isEmpty else { return }
                if var last = runs.last, last.filter({ $0.key != "text" }) == style, last["emoji"] == nil {
                    last["text"] = .string((last["text"]?.asString ?? "") + string)
                    runs[runs.count - 1] = last
                } else {
                    var run = style
                    run["text"] = .string(string)
                    runs.append(run)
                }
            }
            func link(_ url: String) -> String {
                let key = "link\(links.count)"
                links[key] = url
                return key
            }
            func walk(_ node: RichText, _ style: [String: Value]) {
                var next = style
                switch node {
                case .empty: break
                case let .plain(string): append(string, style)
                case let .bold(inner): next["bold"] = .bool(true); walk(inner, next)
                case let .italic(inner): next["italic"] = .bool(true); walk(inner, next)
                case let .underline(inner): next["underline"] = .bool(true); walk(inner, next)
                case let .strikethrough(inner): next["strike"] = .bool(true); walk(inner, next)
                case let .fixed(inner): next["mono"] = .bool(true); walk(inner, next)
                case let .marked(inner): next["marked"] = .bool(true); walk(inner, next)
                case let .subscript(inner): next["sub"] = .bool(true); walk(inner, next)
                case let .superscript(inner): next["sup"] = .bool(true); walk(inner, next)
                case let .concat(items): items.forEach { walk($0, style) }
                case let .url(inner, url, webpageId):
                    next["link"] = .string(link(url))
                    if webpageId != nil { next["instant"] = .bool(true) }
                    walk(inner, next)
                case let .email(inner, email): next["link"] = .string(link("mailto:\(email)")); walk(inner, next)
                case let .phone(inner, phone): next["link"] = .string(link("tel:\(phone)")); walk(inner, next)
                case let .textAutoUrl(inner): next["link"] = .string(link(inner.plainText)); walk(inner, next)
                case let .textAutoEmail(inner): next["link"] = .string(link("mailto:\(inner.plainText)")); walk(inner, next)
                case let .textAutoPhone(inner): next["link"] = .string(link("tel:\(inner.plainText)")); walk(inner, next)
                case let .textMention(inner), let .textHashtag(inner), let .textBotCommand(inner), let .textCashtag(inner):
                    next["link"] = .string(link(inner.plainText)); walk(inner, next)
                case let .textMentionName(inner, peerId):
                    next["link"] = .string(link("tg://user?id=\(peerId)")); walk(inner, next)
                case let .textBankCard(inner), let .textDate(inner, _, _): walk(inner, style)
                case let .textSpoiler(inner): next["spoiler"] = .bool(true); walk(inner, next)
                case let .textCustomEmoji(fileId, alt):
                    var run = style
                    run["text"] = .string(alt.isEmpty ? " " : alt)
                    run["emoji"] = .string("\(fileId)")
                    runs.append(run)
                case let .anchor(inner, _): walk(inner, style)
                case .image, .formula, .textButton, .textTonAddress:
                    supported = false
                }
            }
            walk(text, [:])
            guard supported else { return nil }
            return runs.map { .record($0) }
        }

        func containsRTL(_ string: String) -> Bool {
            string.unicodeScalars.contains { (0x0590 ... 0x08FF).contains($0.value) || (0xFB1D ... 0xFDFF).contains($0.value) || (0xFE70 ... 0xFEFF).contains($0.value) }
        }
    }
}
