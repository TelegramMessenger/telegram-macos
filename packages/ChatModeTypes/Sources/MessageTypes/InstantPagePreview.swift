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
private let formulaPreviewUTF16Length = formulaPreviewGlyph.utf16.count

private func isPreviewWhitespace(_ unit: UInt16) -> Bool {
    if unit < 0x80 {
        return unit == 0x20 || (unit >= 0x09 && unit <= 0x0D)
    }
    guard let scalar = Unicode.Scalar(unit) else { return false }
    return previewWhitespace.contains(scalar)
}

private func hasPlainText(_ richText: RichText) -> Bool {
    switch richText {
    case .empty, .image:
        return false
    case let .plain(string), let .formula(string), let .textCustomEmoji(_, string):
        return !string.isEmpty
    case let .bold(text), let .italic(text), let .underline(text), let .strikethrough(text),
         let .fixed(text), let .superscript(text), let .`subscript`(text), let .marked(text),
         let .url(text, _, _), let .email(text, _), let .phone(text, _), let .anchor(text, _),
         let .textAutoEmail(text), let .textAutoPhone(text), let .textAutoUrl(text),
         let .textBankCard(text), let .textTonAddress(text), let .textBotCommand(text),
         let .textCashtag(text), let .textHashtag(text), let .textMention(text),
         let .textMentionName(text, _), let .textSpoiler(text), let .textDate(text, _, _):
        return hasPlainText(text)
    case let .textButton(button):
        return hasPlainText(button.text)
    case let .concat(texts):
        for text in texts {
            if hasPlainText(text) {
                return true
            }
        }
        return false
    }
}

private func hasBlocksPlainText(_ blocks: [InstantPageBlock]) -> Bool {
    for block in blocks {
        if hasBlockPlainText(block) {
            return true
        }
    }
    return false
}

private func hasBlockPlainText(_ block: InstantPageBlock) -> Bool {
    switch block {
    case let .title(text), let .subtitle(text), let .authorDate(text, _),
         let .header(text), let .subheader(text), let .heading(text, _),
         let .paragraph(text), let .preformatted(text, _), let .footer(text),
         let .kicker(text), let .relatedArticles(text, _):
        return hasPlainText(text)
    case .formula:
        return true
    case let .list(items, _):
        for item in items {
            switch item {
            case let .text(text, _, _):
                if hasPlainText(text) { return true }
            case let .blocks(blocks, _, _):
                if hasBlocksPlainText(blocks) { return true }
            case .unknown:
                break
            }
        }
        return false
    case let .blockQuote(blocks, caption, _):
        return hasBlocksPlainText(blocks) || hasPlainText(caption)
    case let .pullQuote(text, caption):
        return hasPlainText(text) || hasPlainText(caption)
    case let .cover(inner):
        return hasBlockPlainText(inner)
    case let .table(title, rows, _, _, _):
        if hasPlainText(title) { return true }
        for row in rows {
            for cell in row.cells {
                if let cellText = cell.text, hasPlainText(cellText) {
                    return true
                }
            }
        }
        return false
    case let .details(title, blocks, _):
        return hasPlainText(title) || hasBlocksPlainText(blocks)
    case let .postEmbed(_, _, _, author, _, blocks, caption):
        return hasBlocksPlainText(blocks) || hasPlainText(caption.text) || !author.isEmpty
    case let .collage(items, caption), let .slideshow(items, caption):
        return hasBlocksPlainText(items) || hasPlainText(caption.text)
    case let .buttonRow(_, buttons):
        for button in buttons {
            if hasPlainText(button.text) { return true }
        }
        return false
    case let .image(_, caption, _, _, _),
         let .video(_, caption, _, _, _),
         let .audio(_, caption),
         let .document(_, caption),
         let .webEmbed(_, _, _, caption, _, _, _),
         let .map(_, _, _, _, caption):
        return hasPlainText(caption.text)
    default:
        return false
    }
}

private func appendPreviewRichText(_ richText: RichText, into out: inout String, utf16Length: inout Int, entities: inout [MessageTextEntity], concealSpoilers: Bool, recordEntities: Bool) {
    switch richText {
    case .empty, .image:
        break
    case let .plain(string):
        if !string.isEmpty {
            out.append(string)
            utf16Length += string.utf16.count
        }
    case let .bold(text), let .italic(text), let .underline(text), let .strikethrough(text),
         let .fixed(text), let .superscript(text), let .`subscript`(text), let .marked(text),
         let .url(text, _, _), let .email(text, _), let .phone(text, _), let .anchor(text, _),
         let .textAutoEmail(text), let .textAutoPhone(text), let .textAutoUrl(text),
         let .textBankCard(text), let .textTonAddress(text), let .textBotCommand(text),
         let .textCashtag(text), let .textHashtag(text), let .textMention(text),
         let .textMentionName(text, _), let .textDate(text, _, _):
        appendPreviewRichText(text, into: &out, utf16Length: &utf16Length, entities: &entities, concealSpoilers: concealSpoilers, recordEntities: recordEntities)
    case let .textSpoiler(text):
        guard concealSpoilers else {
            appendPreviewRichText(text, into: &out, utf16Length: &utf16Length, entities: &entities, concealSpoilers: false, recordEntities: recordEntities)
            break
        }
        var hidden = ""
        var hiddenLen = 0
        var discarded: [MessageTextEntity] = []
        appendPreviewRichText(text, into: &hidden, utf16Length: &hiddenLen, entities: &discarded, concealSpoilers: true, recordEntities: false)
        let spoiled = hidden.spoiler(NSRange(location: 0, length: hiddenLen))
        out.append(spoiled)
        utf16Length += spoiled.utf16.count
    case let .concat(texts):
        for text in texts {
            appendPreviewRichText(text, into: &out, utf16Length: &utf16Length, entities: &entities, concealSpoilers: concealSpoilers, recordEntities: recordEntities)
        }
    case let .textButton(button):
        appendPreviewRichText(button.text, into: &out, utf16Length: &utf16Length, entities: &entities, concealSpoilers: concealSpoilers, recordEntities: recordEntities)
    case .formula:
        out.append(formulaPreviewGlyph)
        utf16Length += formulaPreviewUTF16Length
    case let .textCustomEmoji(fileId, alt):
        let lower = utf16Length
        if !alt.isEmpty {
            out.append(alt)
            utf16Length += alt.utf16.count
            if recordEntities {
                entities.append(MessageTextEntity(range: lower ..< utf16Length, type: .CustomEmoji(stickerPack: nil, fileId: fileId)))
            }
        }
    }
}

private func appendPreviewBlocks(_ blocks: [InstantPageBlock], into out: inout String, utf16Length: inout Int, entities: inout [MessageTextEntity], concealSpoilers: Bool, recordEntities: Bool) {
    var hasEmitted = false
    for block in blocks {
        guard hasBlockPlainText(block) else { continue }
        if hasEmitted {
            out.append(" ")
            utf16Length += 1
        }
        appendPreviewBlock(block, into: &out, utf16Length: &utf16Length, entities: &entities, concealSpoilers: concealSpoilers, recordEntities: recordEntities)
        hasEmitted = true
    }
}

private func appendPreviewBlock(_ block: InstantPageBlock, into out: inout String, utf16Length: inout Int, entities: inout [MessageTextEntity], concealSpoilers: Bool, recordEntities: Bool) {
    switch block {
    case let .title(text), let .subtitle(text), let .authorDate(text, _),
         let .header(text), let .subheader(text), let .heading(text, _),
         let .paragraph(text), let .preformatted(text, _), let .footer(text),
         let .kicker(text), let .relatedArticles(text, _):
        appendPreviewRichText(text, into: &out, utf16Length: &utf16Length, entities: &entities, concealSpoilers: concealSpoilers, recordEntities: recordEntities)
    case .formula:
        out.append(formulaPreviewGlyph)
        utf16Length += formulaPreviewUTF16Length
    case let .list(items, ordered):
        let hasExplicitNumbers = ordered && items.contains { explicitListNumber($0.num) != nil }
        var counter = 0
        for item in items {
            let number: String?
            let checked: Bool?
            let itemText: RichText?
            let itemBlocks: [InstantPageBlock]?
            switch item {
            case let .text(text, n, c):
                guard hasPlainText(text) else { continue }
                itemText = text
                itemBlocks = nil
                number = n
                checked = c
            case let .blocks(blocks, n, c):
                guard hasBlocksPlainText(blocks) else { continue }
                itemText = nil
                itemBlocks = blocks
                number = n
                checked = c
            case .unknown:
                continue
            }
            if counter > 0 {
                out.append(", ")
                utf16Length += 2
            }
            counter += 1
            let isChecked = checked ?? [markdownTaskListCheckedNumber: true, markdownTaskListUncheckedNumber: false][number ?? ""]
            if let isChecked = isChecked {
                out.append(isChecked ? "☑ " : "☐ ")
                utf16Length += 2
            } else if ordered {
                let marker = hasExplicitNumbers ? explicitListNumber(number).map { "\($0). " } ?? "" : "\(counter). "
                out.append(marker)
                utf16Length += marker.utf16.count
            } else {
                out.append("• ")
                utf16Length += 2
            }
            if let itemText {
                appendPreviewRichText(itemText, into: &out, utf16Length: &utf16Length, entities: &entities, concealSpoilers: concealSpoilers, recordEntities: recordEntities)
            } else if let itemBlocks {
                appendPreviewBlocks(itemBlocks, into: &out, utf16Length: &utf16Length, entities: &entities, concealSpoilers: concealSpoilers, recordEntities: recordEntities)
            }
        }
    case let .blockQuote(blocks, caption, _):
        if hasBlocksPlainText(blocks) {
            appendPreviewBlocks(blocks, into: &out, utf16Length: &utf16Length, entities: &entities, concealSpoilers: concealSpoilers, recordEntities: recordEntities)
        } else {
            appendPreviewRichText(caption, into: &out, utf16Length: &utf16Length, entities: &entities, concealSpoilers: concealSpoilers, recordEntities: recordEntities)
        }
    case let .pullQuote(text, caption):
        if hasPlainText(text) {
            appendPreviewRichText(text, into: &out, utf16Length: &utf16Length, entities: &entities, concealSpoilers: concealSpoilers, recordEntities: recordEntities)
        } else {
            appendPreviewRichText(caption, into: &out, utf16Length: &utf16Length, entities: &entities, concealSpoilers: concealSpoilers, recordEntities: recordEntities)
        }
    case let .cover(inner):
        appendPreviewBlock(inner, into: &out, utf16Length: &utf16Length, entities: &entities, concealSpoilers: concealSpoilers, recordEntities: recordEntities)
    case let .table(title, rows, _, _, _):
        if hasPlainText(title) {
            appendPreviewRichText(title, into: &out, utf16Length: &utf16Length, entities: &entities, concealSpoilers: concealSpoilers, recordEntities: recordEntities)
        } else {
            var hasEmitted = false
            for row in rows {
                for cell in row.cells {
                    if let cellText = cell.text, hasPlainText(cellText) {
                        if hasEmitted {
                            out.append(" ")
                            utf16Length += 1
                        }
                        appendPreviewRichText(cellText, into: &out, utf16Length: &utf16Length, entities: &entities, concealSpoilers: concealSpoilers, recordEntities: recordEntities)
                        hasEmitted = true
                    }
                }
            }
        }
    case let .details(title, blocks, _):
        if hasPlainText(title) {
            appendPreviewRichText(title, into: &out, utf16Length: &utf16Length, entities: &entities, concealSpoilers: concealSpoilers, recordEntities: recordEntities)
        } else if hasBlocksPlainText(blocks) {
            appendPreviewBlocks(blocks, into: &out, utf16Length: &utf16Length, entities: &entities, concealSpoilers: concealSpoilers, recordEntities: recordEntities)
        }
    case let .postEmbed(_, _, _, author, _, blocks, caption):
        if hasBlocksPlainText(blocks) {
            appendPreviewBlocks(blocks, into: &out, utf16Length: &utf16Length, entities: &entities, concealSpoilers: concealSpoilers, recordEntities: recordEntities)
        } else if hasPlainText(caption.text) {
            appendPreviewRichText(caption.text, into: &out, utf16Length: &utf16Length, entities: &entities, concealSpoilers: concealSpoilers, recordEntities: recordEntities)
        } else if !author.isEmpty {
            out.append(author)
            utf16Length += author.utf16.count
        }
    case let .collage(items, caption), let .slideshow(items, caption):
        if hasBlocksPlainText(items) {
            appendPreviewBlocks(items, into: &out, utf16Length: &utf16Length, entities: &entities, concealSpoilers: concealSpoilers, recordEntities: recordEntities)
        } else if hasPlainText(caption.text) {
            appendPreviewRichText(caption.text, into: &out, utf16Length: &utf16Length, entities: &entities, concealSpoilers: concealSpoilers, recordEntities: recordEntities)
        }
    case let .buttonRow(_, buttons):
        var hasEmitted = false
        for button in buttons {
            if hasPlainText(button.text) {
                if hasEmitted {
                    out.append(" ")
                    utf16Length += 1
                }
                appendPreviewRichText(button.text, into: &out, utf16Length: &utf16Length, entities: &entities, concealSpoilers: concealSpoilers, recordEntities: recordEntities)
                hasEmitted = true
            }
        }
    case let .image(_, caption, _, _, _),
         let .video(_, caption, _, _, _),
         let .audio(_, caption),
         let .document(_, caption),
         let .webEmbed(_, _, _, caption, _, _, _),
         let .map(_, _, _, _, caption):
        if hasPlainText(caption.text) {
            appendPreviewRichText(caption.text, into: &out, utf16Length: &utf16Length, entities: &entities, concealSpoilers: concealSpoilers, recordEntities: recordEntities)
        }
    default:
        break
    }
}

private func instantPagePreviewInternal(_ instantPage: InstantPage, concealSpoilers: Bool, recordEntities: Bool) -> (text: String, entities: [MessageTextEntity]) {
    var out = ""
    var outUTF16 = 0
    var entities: [MessageTextEntity] = []
    var total = 0
    var frag = ""
    var fragEntities: [MessageTextEntity] = []
    for block in instantPage.blocks {
        frag.removeAll(keepingCapacity: true)
        if recordEntities {
            fragEntities.removeAll(keepingCapacity: true)
        }
        var fragUTF16 = 0
        appendPreviewBlock(block, into: &frag, utf16Length: &fragUTF16, entities: &fragEntities, concealSpoilers: concealSpoilers, recordEntities: recordEntities)
        guard fragUTF16 > 0 else {
            continue
        }
        let utf16 = frag.utf16
        var startIdx = utf16.startIndex
        var startOffset = 0
        while startIdx < utf16.endIndex, isPreviewWhitespace(utf16[startIdx]) {
            startIdx = utf16.index(after: startIdx)
            startOffset += 1
        }
        var endIdx = utf16.endIndex
        var endOffset = fragUTF16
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
        if startOffset == 0 && endOffset == fragUTF16 {
            out.append(frag)
        } else {
            out.append(contentsOf: frag[startIdx ..< endIdx])
        }
        outUTF16 += trimmedLen
        if recordEntities, !fragEntities.isEmpty {
            if startOffset == 0 && endOffset == fragUTF16 {
                for entity in fragEntities {
                    entities.append(MessageTextEntity(range: (base + entity.range.lowerBound) ..< (base + entity.range.upperBound), type: entity.type))
                }
            } else {
                for entity in fragEntities {
                    let lo = entity.range.lowerBound - startOffset
                    let hi = entity.range.upperBound - startOffset
                    if lo >= 0, hi <= trimmedLen, lo < hi {
                        entities.append(MessageTextEntity(range: (base + lo) ..< (base + hi), type: entity.type))
                    }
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
    return instantPagePreviewInternal(instantPage, concealSpoilers: concealSpoilers, recordEntities: true)
}

package func instantPagePreviewText(_ instantPage: InstantPage, concealSpoilers: Bool = false) -> String {
    return instantPagePreviewInternal(instantPage, concealSpoilers: concealSpoilers, recordEntities: false).text
}
