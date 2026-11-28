import Foundation
import TelegramCore

enum AgentRichText {
    static func text(_ page: InstantPage) -> String {
        var lines: [String] = []
        append(page.blocks, to: &lines)
        return lines.joined(separator: "\n")
    }

    private static func append(_ blocks: [InstantPageBlock], to lines: inout [String]) {
        for block in blocks {
            append(block, to: &lines)
        }
    }

    private static func add(_ text: RichText?, prefix: String = "", to lines: inout [String]) {
        guard let value = text?.plainText.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
            return
        }
        lines.append(prefix + value)
    }

    private static func add(_ caption: InstantPageCaption, media: String, to lines: inout [String]) {
        let text = [caption.text.plainText, caption.credit.plainText].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: " — ")
        lines.append(text.isEmpty ? "[\(media)]" : "[\(media): \(text)]")
    }

    private static func nested(_ blocks: [InstantPageBlock], prefix: String, to lines: inout [String]) {
        var inner: [String] = []
        append(blocks, to: &inner)
        lines.append(contentsOf: inner.map { prefix + $0 })
    }

    private static func append(_ block: InstantPageBlock, to lines: inout [String]) {
        switch block {
        case let .title(text), let .subtitle(text), let .header(text), let .subheader(text), let .paragraph(text), let .footer(text), let .kicker(text):
            add(text, to: &lines)
        case let .heading(text, _):
            add(text, to: &lines)
        case let .authorDate(author, _):
            add(author, to: &lines)
        case let .preformatted(text, _):
            add(text, to: &lines)
        case let .formula(latex):
            lines.append(latex)
        case let .list(items, ordered):
            for (index, item) in items.enumerated() {
                let marker = ordered ? "\(index + 1). " : "• "
                switch item {
                case let .text(text, _, _):
                    add(text, prefix: marker, to: &lines)
                case let .blocks(blocks, _, _):
                    var inner: [String] = []
                    append(blocks, to: &inner)
                    if !inner.isEmpty {
                        lines.append(marker + inner.joined(separator: " "))
                    }
                case .unknown:
                    break
                }
            }
        case let .blockQuote(blocks, caption, _):
            nested(blocks, prefix: "> ", to: &lines)
            add(caption, to: &lines)
        case let .pullQuote(text, caption):
            add(text, prefix: "> ", to: &lines)
            add(caption, to: &lines)
        case let .image(_, caption, _, _, _):
            add(caption, media: "image", to: &lines)
        case let .video(_, caption, _, _, _):
            add(caption, media: "video", to: &lines)
        case let .audio(_, caption):
            add(caption, media: "audio", to: &lines)
        case let .document(_, caption):
            add(caption, media: "file", to: &lines)
        case let .webEmbed(url, _, _, caption, _, _, _):
            add(caption, media: url.map { "embed \($0)" } ?? "embed", to: &lines)
        case let .postEmbed(url, _, _, author, _, blocks, caption):
            lines.append("[post by \(author): \(url)]")
            nested(blocks, prefix: "  ", to: &lines)
            add(caption.text, to: &lines)
        case let .collage(items, caption), let .slideshow(items, caption):
            append(items, to: &lines)
            add(caption.text, to: &lines)
        case let .cover(block):
            append(block, to: &lines)
        case let .table(title, rows, _, _, _):
            add(title, to: &lines)
            for row in rows {
                let cells = row.cells.map { ($0.text?.plainText ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
                if cells.contains(where: { !$0.isEmpty }) {
                    lines.append(cells.joined(separator: " | "))
                }
            }
        case let .details(title, blocks, _):
            add(title, to: &lines)
            nested(blocks, prefix: "  ", to: &lines)
        case let .relatedArticles(title, _):
            add(title, to: &lines)
        case let .map(_, _, _, _, caption):
            add(caption, media: "map", to: &lines)
        default:
            break
        }
    }
}
