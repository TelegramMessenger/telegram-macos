import Foundation
import TelegramCore
import TelegramRust

let markdownTaskListUncheckedNumber = "\u{001f}tg-md-task:unchecked"
let markdownTaskListCheckedNumber = "\u{001f}tg-md-task:checked"

private struct PreviewEncoder {
    var out: [UInt8] = []

    mutating func put32(_ value: Int) {
        let u = UInt32(value)
        out.append(UInt8(truncatingIfNeeded: u)); out.append(UInt8(truncatingIfNeeded: u >> 8))
        out.append(UInt8(truncatingIfNeeded: u >> 16)); out.append(UInt8(truncatingIfNeeded: u >> 24))
    }

    mutating func put64(_ value: Int64) {
        let u = UInt64(bitPattern: value)
        for shift in stride(from: 0, to: 64, by: 8) { out.append(UInt8(truncatingIfNeeded: u >> shift)) }
    }

    mutating func putString(_ string: String) {
        put32(string.utf8.count)
        out.append(contentsOf: string.utf8)
    }

    mutating func putEmpty() {
        out.append(0)
        put32(0)
    }

    mutating func encodeRich(_ richText: RichText) {
        switch richText {
        case .empty, .image:
            putEmpty()
        case let .plain(string):
            out.append(0); putString(string)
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
            out.append(4); put32(texts.count)
            for text in texts { encodeRich(text) }
        case let .textButton(button):
            encodeRich(button.text)
        case .formula:
            out.append(2)
        case let .textCustomEmoji(fileId, alt):
            out.append(1); put64(fileId); putString(alt)
        }
    }

    mutating func encodeBlocks(_ blocks: [InstantPageBlock]) {
        out.append(5); put32(blocks.count)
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
            out.append(7); out.append(ordered ? 1 : 0); put32(valid.count)
            for item in valid {
                switch item {
                case let .text(text, number, checked):
                    if let number { out.append(1); putString(number) } else { out.append(0) }
                    out.append(checked.map { $0 ? 2 : 1 } ?? 0)
                    encodeRich(text)
                case let .blocks(blocks, number, checked):
                    if let number { out.append(1); putString(number) } else { out.append(0) }
                    out.append(checked.map { $0 ? 2 : 1 } ?? 0)
                    encodeBlocks(blocks)
                case .unknown:
                    break
                }
            }
        case let .blockQuote(blocks, caption, _):
            out.append(6); put32(2); encodeBlocks(blocks); encodeRich(caption)
        case let .pullQuote(text, caption):
            out.append(6); put32(2); encodeRich(text); encodeRich(caption)
        case let .cover(inner):
            encodeBlock(inner)
        case let .table(title, rows, _, _, _):
            let cellTexts = rows.flatMap(\.cells).compactMap(\.text)
            out.append(6); put32(2); encodeRich(title)
            out.append(5); put32(cellTexts.count)
            for cellText in cellTexts { encodeRich(cellText) }
        case let .details(title, blocks, _):
            out.append(6); put32(2); encodeRich(title); encodeBlocks(blocks)
        case let .postEmbed(_, _, _, author, _, blocks, caption):
            out.append(6); put32(3); encodeBlocks(blocks); encodeRich(caption.text); out.append(0); putString(author)
        case let .collage(items, caption), let .slideshow(items, caption):
            out.append(6); put32(2); encodeBlocks(items); encodeRich(caption.text)
        case let .buttonRow(_, buttons):
            out.append(5); put32(buttons.count)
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
    encoder.put32(instantPage.blocks.count)
    for block in instantPage.blocks { encoder.encodeBlock(block) }
    guard let bytes = telegram_message_preview(0, encoder.out, encoder.out.count).bytes else { return ("", []) }
    var c = 0
    func next32() -> Int? {
        guard bytes.count - c >= 4 else { return nil }
        let v = UInt32(bytes[c]) | (UInt32(bytes[c + 1]) << 8) | (UInt32(bytes[c + 2]) << 16) | (UInt32(bytes[c + 3]) << 24)
        c += 4; return Int(v)
    }
    func next64() -> Int64? {
        guard bytes.count - c >= 8 else { return nil }
        let v = (0 ..< 8).reduce(UInt64(0)) { $0 | UInt64(bytes[c + $1]) << ($1 * 8) }
        c += 8; return Int64(bitPattern: v)
    }
    guard let textLen = next32(), bytes.count - c >= textLen else { return ("", []) }
    let text = String(decoding: bytes[c ..< c + textLen], as: UTF8.self); c += textLen
    guard let count = next32() else { return (text, []) }
    var entities: [MessageTextEntity] = []; entities.reserveCapacity(count)
    for _ in 0 ..< count {
        guard let lo = next32(), let hi = next32(), let fileId = next64(), lo <= hi else { return (text, []) }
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
