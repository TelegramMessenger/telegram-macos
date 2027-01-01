import Foundation
import TelegramCore
import TelegramRust

let markdownTaskListUncheckedNumber = "\u{001f}tg-md-task:unchecked"
let markdownTaskListCheckedNumber = "\u{001f}tg-md-task:checked"

private struct PreviewEncoder {
    var out: [UInt8] = []

    mutating func putEmpty() {
        out.append(0)
        out.append(littleEndian: UInt32(0))
    }

    mutating func encodeRich(_ richText: RichText) {
        switch richText {
        case .empty, .image:
            putEmpty()
        case let .plain(string):
            out.append(0); out.append(counted: string.utf8)
        case let .bold(text), let .italic(text), let .underline(text), let .strikethrough(text),
             let .fixed(text), let .superscript(text), let .`subscript`(text), let .marked(text),
             let .url(text, _, _), let .email(text, _), let .phone(text, _), let .anchor(text, _),
             let .textAutoEmail(text), let .textAutoPhone(text), let .textAutoUrl(text),
             let .textBankCard(text), let .textTonAddress(text), let .textBotCommand(text),
             let .textCashtag(text), let .textHashtag(text), let .textMention(text),
             let .textMentionName(text, _), let .textDate(text, _, _), let .textCustom(text, _):
            encodeRich(text)
        case let .textSpoiler(text):
            out.append(3); encodeRich(text)
        case let .concat(texts):
            out.append(4); out.append(littleEndian: UInt32(texts.count))
            for text in texts { encodeRich(text) }
        case let .textButton(button):
            encodeRich(button.text)
        case .formula:
            out.append(2)
        case let .textCustomEmoji(fileId, alt):
            out.append(1); out.append(littleEndian: fileId); out.append(counted: alt.utf8)
        }
    }

    mutating func encodeBlocks(_ blocks: [InstantPageBlock]) {
        out.append(5); out.append(littleEndian: UInt32(blocks.count))
        for block in blocks { encodeBlock(block) }
    }

    mutating func encodeBlock(_ block: InstantPageBlock) {
        switch block {
        case let .title(text), let .subtitle(text), let .authorDate(text, _),
             let .header(text), let .subheader(text), let .heading(text, _),
             let .paragraph(text), let .preformatted(text, _), let .footer(text),
             let .kicker(text), let .relatedArticles(text, _):
            encodeRich(text)
        case .formula:
            out.append(2)
        case let .list(items, ordered):
            let valid = items.filter { if case .unknown = $0 { return false }; return true }
            out.append(7); out.append(ordered ? 1 : 0); out.append(littleEndian: UInt32(valid.count))
            for item in valid {
                switch item {
                case let .text(text, number, checked):
                    if let number { out.append(1); out.append(counted: number.utf8) } else { out.append(0) }
                    out.append(checked.map { $0 ? 2 : 1 } ?? 0)
                    encodeRich(text)
                case let .blocks(blocks, number, checked):
                    if let number { out.append(1); out.append(counted: number.utf8) } else { out.append(0) }
                    out.append(checked.map { $0 ? 2 : 1 } ?? 0)
                    encodeBlocks(blocks)
                case .unknown:
                    break
                }
            }
        case let .blockQuote(blocks, caption, _):
            out.append(6); out.append(littleEndian: UInt32(2)); encodeBlocks(blocks); encodeRich(caption)
        case let .pullQuote(text, caption):
            out.append(6); out.append(littleEndian: UInt32(2)); encodeRich(text); encodeRich(caption)
        case let .cover(inner):
            encodeBlock(inner)
        case let .table(title, rows, _, _, _):
            let cellTexts = rows.flatMap(\.cells).compactMap(\.text)
            out.append(6); out.append(littleEndian: UInt32(2)); encodeRich(title)
            out.append(5); out.append(littleEndian: UInt32(cellTexts.count))
            for cellText in cellTexts { encodeRich(cellText) }
        case let .details(title, blocks, _):
            out.append(6); out.append(littleEndian: UInt32(2)); encodeRich(title); encodeBlocks(blocks)
        case let .postEmbed(_, _, _, author, _, blocks, caption):
            out.append(6); out.append(littleEndian: UInt32(3)); encodeBlocks(blocks); encodeRich(caption.text); out.append(0); out.append(counted: author.utf8)
        case let .collage(items, caption), let .slideshow(items, caption):
            out.append(6); out.append(littleEndian: UInt32(2)); encodeBlocks(items); encodeRich(caption.text)
        case let .buttonRow(_, buttons):
            out.append(5); out.append(littleEndian: UInt32(buttons.count))
            for button in buttons { encodeRich(button.text) }
        case let .image(_, caption, _, _, _),
             let .video(_, caption, _, _, _),
             let .audio(_, caption),
             let .document(_, caption),
             let .webEmbed(_, _, _, caption, _, _, _),
             let .map(_, _, _, _, caption):
            encodeRich(caption.text)
        default:
            putEmpty()
        }
    }
}

private func instantPagePreviewInternal(_ instantPage: InstantPage, concealSpoilers: Bool, recordEntities: Bool) -> (text: String, entities: [MessageTextEntity]) {
    guard !instantPage.blocks.isEmpty else { return ("", []) }
    var encoder = PreviewEncoder()
    encoder.out.append((concealSpoilers ? 1 : 0) | (recordEntities ? 2 : 0))
    encoder.out.append(littleEndian: UInt32(instantPage.blocks.count))
    for block in instantPage.blocks { encoder.encodeBlock(block) }
    guard let bytes = telegram_message_preview(0, encoder.out, encoder.out.count).bytes else { return ("", []) }
    var reader = TelegramRustReader(bytes)
    guard let text = reader.string() else { return ("", []) }
    guard let count = reader.items(of: 16) else { return (text, []) }
    var entities: [MessageTextEntity] = []; entities.reserveCapacity(count)
    for _ in 0 ..< count {
        guard let lo = reader.count(), let hi = reader.count(), let fileId = reader.word(Int64.self), lo <= hi else { return (text, []) }
        entities.append(MessageTextEntity(range: lo ..< hi, type: .CustomEmoji(stickerPack: nil, fileId: fileId)))
    }
    return (text, entities)
}

public func instantPagePreview(_ instantPage: InstantPage, concealSpoilers: Bool = false) -> (text: String, entities: [MessageTextEntity]) {
    instantPagePreviewInternal(instantPage, concealSpoilers: concealSpoilers, recordEntities: true)
}

package func instantPagePreviewText(_ instantPage: InstantPage, concealSpoilers: Bool = false) -> String {
    instantPagePreviewInternal(instantPage, concealSpoilers: concealSpoilers, recordEntities: false).text
}
