import Foundation
import TelegramCore
import FoundationUtils

let markdownTaskListUncheckedNumber = "\u{001f}tg-md-task:unchecked"
let markdownTaskListCheckedNumber = "\u{001f}tg-md-task:checked"

private func explicitListNumber(_ number: String?) -> String? {
    guard let number, !number.isEmpty, number != markdownTaskListCheckedNumber, number != markdownTaskListUncheckedNumber else { return nil }
    return number
}

private let previewWhitespace = CharacterSet.whitespacesAndNewlines
private let formulaPreviewGlyph = "𝑓𝑥"

private func isPreviewWhitespace(_ unit: UInt16) -> Bool {
    if unit < 0x80 {
        return unit == 0x20 || (unit >= 0x09 && unit <= 0x0D)
    }
    guard let scalar = Unicode.Scalar(unit) else { return false }
    return previewWhitespace.contains(scalar)
}

private struct InstantPagePreviewBuilder {
    var out = ""
    var utf16Length = 0
    var entities: [MessageTextEntity] = []
    let concealSpoilers: Bool
    let recordEntities: Bool

    mutating func append(_ string: String) {
        guard !string.isEmpty else { return }
        out.append(string)
        utf16Length += string.utf16.count
    }

    mutating func tryAppend(_ body: (inout Self) -> Bool) -> Bool {
        let startIndex = out.endIndex
        let startLength = utf16Length
        let startEntities = entities.count
        if body(&self) {
            return true
        }
        out.removeSubrange(startIndex...)
        utf16Length = startLength
        entities.removeSubrange(startEntities...)
        return false
    }

    mutating func appendSeparated(_ separator: String, emitted: inout Bool, _ body: (inout Self) -> Bool) -> Bool {
        let added = tryAppend { builder in
            if emitted {
                builder.append(separator)
            }
            return body(&builder)
        }
        if added {
            emitted = true
        }
        return added
    }

    @discardableResult
    mutating func appendRichText(_ richText: RichText) -> Bool {
        switch richText {
        case .empty, .image:
            return false
        case let .plain(string):
            guard !string.isEmpty else { return false }
            append(string)
            return true
        case let .bold(text), let .italic(text), let .underline(text), let .strikethrough(text),
             let .fixed(text), let .superscript(text), let .`subscript`(text), let .marked(text),
             let .url(text, _, _), let .email(text, _), let .phone(text, _), let .anchor(text, _),
             let .textAutoEmail(text), let .textAutoPhone(text), let .textAutoUrl(text),
             let .textBankCard(text), let .textTonAddress(text), let .textBotCommand(text),
             let .textCashtag(text), let .textHashtag(text), let .textMention(text),
             let .textMentionName(text, _), let .textDate(text, _, _):
            return appendRichText(text)
        case let .textSpoiler(text):
            guard concealSpoilers else {
                return appendRichText(text)
            }
            var inner = InstantPagePreviewBuilder(concealSpoilers: true, recordEntities: false)
            guard inner.appendRichText(text) else { return false }
            append(inner.out.spoiler(NSRange(location: 0, length: inner.utf16Length)))
            return true
        case let .concat(texts):
            var emitted = false
            for text in texts {
                if appendRichText(text) {
                    emitted = true
                }
            }
            return emitted
        case let .textButton(button):
            return appendRichText(button.text)
        case .formula:
            append(formulaPreviewGlyph)
            return true
        case let .textCustomEmoji(fileId, alt):
            guard !alt.isEmpty else { return false }
            let lower = utf16Length
            append(alt)
            if recordEntities {
                entities.append(MessageTextEntity(range: lower ..< utf16Length, type: .CustomEmoji(stickerPack: nil, fileId: fileId)))
            }
            return true
        }
    }

    @discardableResult
    mutating func appendBlocks(_ blocks: [InstantPageBlock]) -> Bool {
        var emitted = false
        for block in blocks {
            _ = appendSeparated(" ", emitted: &emitted) { $0.appendBlock(block) }
        }
        return emitted
    }

    @discardableResult
    mutating func appendBlock(_ block: InstantPageBlock) -> Bool {
        switch block {
        case let .title(text), let .subtitle(text), let .authorDate(text, _),
             let .header(text), let .subheader(text), let .heading(text, _),
             let .paragraph(text), let .preformatted(text, _), let .footer(text),
             let .kicker(text), let .relatedArticles(text, _):
            return appendRichText(text)
        case .formula:
            append(formulaPreviewGlyph)
            return true
        case let .list(items, ordered):
            let hasExplicitNumbers = ordered && items.contains { explicitListNumber($0.num) != nil }
            var counter = 0
            for item in items {
                let added = tryAppend { builder in
                    let number: String?
                    let checked: Bool?
                    switch item {
                    case let .text(_, n, c), let .blocks(_, n, c):
                        number = n
                        checked = c
                    case .unknown:
                        return false
                    }
                    if counter > 0 {
                        builder.append(", ")
                    }
                    let nextNumber = counter + 1
                    let isChecked = checked ?? [markdownTaskListCheckedNumber: true, markdownTaskListUncheckedNumber: false][number ?? ""]
                    if let isChecked {
                        builder.append(isChecked ? "☑ " : "☐ ")
                    } else if ordered {
                        builder.append(hasExplicitNumbers ? explicitListNumber(number).map { "\($0). " } ?? "" : "\(nextNumber). ")
                    } else {
                        builder.append("• ")
                    }
                    switch item {
                    case let .text(text, _, _):
                        return builder.appendRichText(text)
                    case let .blocks(blocks, _, _):
                        return builder.appendBlocks(blocks)
                    case .unknown:
                        return false
                    }
                }
                if added {
                    counter += 1
                }
            }
            return counter > 0
        case let .blockQuote(blocks, caption, _):
            return appendBlocks(blocks) || appendRichText(caption)
        case let .pullQuote(text, caption):
            return appendRichText(text) || appendRichText(caption)
        case let .cover(inner):
            return appendBlock(inner)
        case let .table(title, rows, _, _, _):
            if appendRichText(title) {
                return true
            }
            var emitted = false
            for row in rows {
                for cell in row.cells {
                    if let cellText = cell.text {
                        _ = appendSeparated(" ", emitted: &emitted) { $0.appendRichText(cellText) }
                    }
                }
            }
            return emitted
        case let .details(title, blocks, _):
            return appendRichText(title) || appendBlocks(blocks)
        case let .postEmbed(_, _, _, author, _, blocks, caption):
            if appendBlocks(blocks) || appendRichText(caption.text) {
                return true
            }
            guard !author.isEmpty else { return false }
            append(author)
            return true
        case let .collage(items, caption), let .slideshow(items, caption):
            return appendBlocks(items) || appendRichText(caption.text)
        case let .buttonRow(_, buttons):
            var emitted = false
            for button in buttons {
                _ = appendSeparated(" ", emitted: &emitted) { $0.appendRichText(button.text) }
            }
            return emitted
        case let .image(_, caption, _, _, _),
             let .video(_, caption, _, _, _),
             let .audio(_, caption),
             let .document(_, caption),
             let .webEmbed(_, _, _, caption, _, _, _),
             let .map(_, _, _, _, caption):
            return appendRichText(caption.text)
        default:
            return false
        }
    }
}

private func instantPagePreviewInternal(_ instantPage: InstantPage, concealSpoilers: Bool, recordEntities: Bool) -> (text: String, entities: [MessageTextEntity]) {
    var out = ""
    var outUTF16 = 0
    var entities: [MessageTextEntity] = []
    var total = 0
    var fragment = InstantPagePreviewBuilder(concealSpoilers: concealSpoilers, recordEntities: recordEntities)
    for block in instantPage.blocks {
        fragment.out.removeAll(keepingCapacity: true)
        fragment.utf16Length = 0
        if recordEntities {
            fragment.entities.removeAll(keepingCapacity: true)
        }
        guard fragment.appendBlock(block), fragment.utf16Length > 0 else {
            continue
        }
        let utf16 = fragment.out.utf16
        var startIdx = utf16.startIndex
        var startOffset = 0
        while startIdx < utf16.endIndex, isPreviewWhitespace(utf16[startIdx]) {
            startIdx = utf16.index(after: startIdx)
            startOffset += 1
        }
        var endIdx = utf16.endIndex
        var endOffset = fragment.utf16Length
        while endIdx > startIdx {
            let prev = utf16.index(before: endIdx)
            if !isPreviewWhitespace(utf16[prev]) {
                break
            }
            endIdx = prev
            endOffset -= 1
        }
        let trimmedLen = endOffset - startOffset
        if trimmedLen == 0 {
            continue
        }
        if outUTF16 > 0 {
            out.append(" ")
            outUTF16 += 1
        }
        let base = outUTF16
        if startOffset == 0 && endOffset == fragment.utf16Length {
            out.append(fragment.out)
        } else {
            out.append(contentsOf: fragment.out[startIdx ..< endIdx])
        }
        outUTF16 += trimmedLen
        if recordEntities, !fragment.entities.isEmpty {
            for entity in fragment.entities {
                let lo = entity.range.lowerBound - startOffset
                let hi = entity.range.upperBound - startOffset
                if lo >= 0, hi <= trimmedLen, lo < hi {
                    entities.append(MessageTextEntity(range: (base + lo) ..< (base + hi), type: entity.type))
                }
            }
        }
        total += trimmedLen
        if total > 140 {
            break
        }
    }
    return (out, entities)
}

public func instantPagePreview(_ instantPage: InstantPage, concealSpoilers: Bool = false) -> (text: String, entities: [MessageTextEntity]) {
    instantPagePreviewInternal(instantPage, concealSpoilers: concealSpoilers, recordEntities: true)
}

package func instantPagePreviewText(_ instantPage: InstantPage, concealSpoilers: Bool = false) -> String {
    instantPagePreviewInternal(instantPage, concealSpoilers: concealSpoilers, recordEntities: false).text
}
