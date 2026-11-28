import Foundation
import TelegramCore

enum InstantPageAgentText {
    static func text(_ page: InstantPage, title: String) -> String {
        var lines: [String] = []
        append(page.blocks, into: &lines, indent: "")
        if !lines.contains(where: { $0.hasPrefix("# ") }), !title.isEmpty {
            lines.insert("# " + title, at: 0)
        }
        return lines.joined(separator: "\n")
    }

    private static func clean(_ text: RichText) -> String {
        return text.plainText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func caption(_ caption: InstantPageCaption, kind: String, into lines: inout [String], indent: String) {
        let text = clean(caption.text)
        let credit = clean(caption.credit)
        let parts = [text, credit].filter { !$0.isEmpty }
        lines.append(indent + "[\(kind)" + (parts.isEmpty ? "]" : ": " + parts.joined(separator: " — ") + "]"))
    }

    private static func add(_ text: String, prefix: String = "", into lines: inout [String], indent: String) {
        guard !text.isEmpty else {
            return
        }
        lines.append(indent + prefix + text)
    }

    private static func append(_ blocks: [InstantPageBlock], into lines: inout [String], indent: String) {
        for block in blocks {
            switch block {
            case let .title(text):
                add(clean(text), prefix: "# ", into: &lines, indent: indent)
            case let .subtitle(text), let .kicker(text):
                add(clean(text), into: &lines, indent: indent)
            case let .authorDate(author, date):
                let name = clean(author)
                let day = date > 0 ? DateFormatter.localizedString(from: Date(timeIntervalSince1970: TimeInterval(date)), dateStyle: .medium, timeStyle: .none) : ""
                add([name, day].filter { !$0.isEmpty }.joined(separator: " · "), into: &lines, indent: indent)
            case let .header(text):
                add(clean(text), prefix: "## ", into: &lines, indent: indent)
            case let .subheader(text):
                add(clean(text), prefix: "### ", into: &lines, indent: indent)
            case let .heading(text, level):
                add(clean(text), prefix: String(repeating: "#", count: Int(max(1, min(6, level)))) + " ", into: &lines, indent: indent)
            case let .paragraph(text), let .footer(text), let .thinking(text):
                add(clean(text), into: &lines, indent: indent)
            case let .preformatted(text, language):
                let body = text.plainText
                if !body.isEmpty {
                    lines.append(indent + "```" + (language ?? ""))
                    lines.append(body)
                    lines.append(indent + "```")
                }
            case let .formula(latex):
                add(latex, prefix: "$$ ", into: &lines, indent: indent)
            case let .list(items, ordered):
                for (index, item) in items.enumerated() {
                    let marker: (String?, Bool?) -> String = { number, checked in
                        if let checked {
                            return checked ? "[x] " : "[ ] "
                        }
                        if let number, !number.isEmpty {
                            return number + " "
                        }
                        return ordered ? "\(index + 1). " : "- "
                    }
                    switch item {
                    case let .text(text, number, checked):
                        add(clean(text), prefix: marker(number, checked), into: &lines, indent: indent)
                    case let .blocks(blocks, number, checked):
                        var nested: [String] = []
                        append(blocks, into: &nested, indent: indent + "  ")
                        if let first = nested.first {
                            lines.append(indent + marker(number, checked) + first.trimmingCharacters(in: .whitespaces))
                            lines.append(contentsOf: nested.dropFirst())
                        }
                    case .unknown:
                        break
                    }
                }
            case let .blockQuote(blocks, caption, _):
                var nested: [String] = []
                append(blocks, into: &nested, indent: "")
                lines.append(contentsOf: nested.map { indent + "> " + $0 })
                add(clean(caption), prefix: "> — ", into: &lines, indent: indent)
            case let .pullQuote(text, caption):
                add(clean(text), prefix: "> ", into: &lines, indent: indent)
                add(clean(caption), prefix: "> — ", into: &lines, indent: indent)
            case let .image(_, caption, _, _, _):
                self.caption(caption, kind: "image", into: &lines, indent: indent)
            case let .video(_, caption, _, _, _):
                self.caption(caption, kind: "video", into: &lines, indent: indent)
            case let .audio(_, caption):
                self.caption(caption, kind: "audio", into: &lines, indent: indent)
            case let .document(_, caption):
                self.caption(caption, kind: "file", into: &lines, indent: indent)
            case let .buttonRow(_, buttons):
                let labels = buttons.map { clean($0.text) }.filter { !$0.isEmpty }
                if !labels.isEmpty {
                    lines.append(indent + labels.map { "[button \"\($0)\"]" }.joined(separator: " "))
                }
            case let .cover(block):
                append([block], into: &lines, indent: indent)
            case let .webEmbed(url, _, _, caption, _, _, _):
                self.caption(caption, kind: "embed" + (url.map { " " + $0 } ?? ""), into: &lines, indent: indent)
            case let .postEmbed(url, _, _, author, _, blocks, caption):
                lines.append(indent + "[post by \(author): \(url)]")
                append(blocks, into: &lines, indent: indent + "  ")
                self.caption(caption, kind: "caption", into: &lines, indent: indent)
            case let .collage(items, caption), let .slideshow(items, caption):
                append(items, into: &lines, indent: indent)
                if !clean(caption.text).isEmpty {
                    self.caption(caption, kind: "gallery", into: &lines, indent: indent)
                }
            case let .channelBanner(channel):
                if let channel, !channel.title.isEmpty {
                    lines.append(indent + "[channel \(channel.title)]")
                }
            case let .table(title, rows, _, _, _):
                add(clean(title), prefix: "Table: ", into: &lines, indent: indent)
                for (index, row) in rows.enumerated() {
                    let cells = row.cells.map { $0.text.map(clean) ?? "" }
                    lines.append(indent + "| " + cells.joined(separator: " | ") + " |")
                    if index == 0, row.cells.contains(where: { $0.header }) {
                        lines.append(indent + "|" + String(repeating: " --- |", count: cells.count))
                    }
                }
            case let .details(title, blocks, _):
                add(clean(title), prefix: "▸ ", into: &lines, indent: indent)
                append(blocks, into: &lines, indent: indent + "  ")
            case let .relatedArticles(title, articles):
                add(clean(title), prefix: "Related: ", into: &lines, indent: indent)
                for article in articles {
                    lines.append(indent + "- " + (article.title ?? article.url))
                }
            case .map:
                lines.append(indent + "[map]")
            case .unsupported, .divider, .anchor:
                break
            }
        }
    }
}
