import Foundation
import Postbox
import TelegramCore

public func messageReplyQuoteText(_ quote: EngineMessageReplyQuote) -> (text: String, entities: [MessageTextEntity]) {
    guard let richText = quote.richText, !richText.isEmpty else {
        return resolveFormattedDateEntities(quote.text, entities: quote.entities)
    }
    let text = NSMutableString(string: "")
    var entities: [MessageTextEntity] = []
    func append(_ richText: RichText) {
        let start = text.length
        var entityType: MessageTextEntityType?
        switch RichTextMeaning.of(richText) {
        case .empty: break
        case let .text(string): text.append(string)
        case let .parts(parts):
            for part in parts { append(part) }
        case let .styled(style, inner):
            append(inner)
            entityType = replyQuoteEntityType(style)
        case let .linked(link, inner):
            append(inner)
            entityType = replyQuoteEntityType(link)
        case let .anchored(_, inner, _), let .transparent(inner): append(inner)
        case let .atom(atom):
            switch atom {
            case let .customEmoji(fileId, _):
                text.append(atom.emojiPlaceholder ?? "")
                entityType = .CustomEmoji(stickerPack: nil, fileId: fileId)
            case let .button(button): append(button.text)
            case .formula: text.append("𝑓𝑥")
            case .image: text.append(richText.plainText)
            }
        }
        if let entityType, text.length > start {
            entities.append(MessageTextEntity(range: start ..< text.length, type: entityType))
        }
    }
    for (index, part) in richText.enumerated() {
        if index != 0 { text.append("\n") }
        append(part)
    }
    return (text as String, entities)
}

private func replyQuoteEntityType(_ style: RichTextMeaning.Style) -> MessageTextEntityType? {
    switch style {
    case .bold: return .Bold
    case .italic: return .Italic
    case .underline: return .Underline
    case .strikethrough: return .Strikethrough
    case .fixed: return .Code
    case .spoiler: return .Spoiler
    case .marked, .subscript, .superscript: return nil
    }
}

private func replyQuoteEntityType(_ link: RichTextMeaning.Link) -> MessageTextEntityType? {
    switch link {
    case let .url(url, _): return .TextUrl(url: url)
    case .email, .phone: return link.target.map { .TextUrl(url: $0) }
    case let .user(id): return .TextMention(peerId: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(id)))
    case let .date(date, format): return .FormattedDate(format: format, date: date)
    case .detectedURL: return .Url
    case .detectedEmail: return .Email
    case .detectedPhone: return .PhoneNumber
    case .detectedMention: return .Mention
    case .detectedHashtag: return .Hashtag
    case .detectedBotCommand: return .BotCommand
    case .detectedCashtag: return nil
    case .tonAddress: return .TonAddress
    case .bankCard: return .BankCard
    }
}
