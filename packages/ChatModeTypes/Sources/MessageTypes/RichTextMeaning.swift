import Foundation
import Postbox
import TelegramCore

public enum RichTextMeaning: Equatable {
    public enum Style: Equatable {
        case bold, italic, underline, strikethrough, fixed, marked, `subscript`, superscript, spoiler
    }

    public enum Atom: Equatable {
        case formula(latex: String)
        case image(id: MediaId, dimensions: PixelDimensions)
        case customEmoji(fileId: Int64, alt: String)
        case button(InstantPageButton)

        public var emojiPlaceholder: String? {
            if case let .customEmoji(_, alt) = self { return alt.isEmpty ? " " : alt }
            return nil
        }
    }

    public enum Link: Equatable {
        case url(String, webpageId: MediaId?)
        case email(String)
        case phone(String)
        case user(Int64)
        case date(Int32, format: MessageTextEntityType.DateTimeFormat?)
        case detectedURL(String)
        case detectedEmail(String)
        case detectedPhone(String)
        case detectedMention(String)
        case detectedHashtag(String)
        case detectedBotCommand(String)
        case detectedCashtag(String)
        case tonAddress(String)
        case bankCard

        public var target: String? {
            switch self {
            case let .url(url, _): return url
            case let .email(address), let .detectedEmail(address): return "mailto:\(address)"
            case let .phone(number), let .detectedPhone(number): return "tel:\(number)"
            case let .user(id): return "tg://user?id=\(id)"
            case let .detectedURL(text), let .detectedMention(text), let .detectedHashtag(text), let .detectedBotCommand(text), let .detectedCashtag(text): return text
            case let .tonAddress(address):
                var components = URLComponents(string: "https://t.me/sendgrams")
                components?.queryItems = [URLQueryItem(name: "to", value: address)]
                return components?.string ?? address
            case .date, .bankCard: return nil
            }
        }

        public var isWritten: Bool {
            switch self {
            case .url, .email, .phone, .user, .date: return true
            default: return false
            }
        }
    }

    case empty
    case text(String)
    case parts([RichText])
    case styled(Style, RichText)
    case linked(Link, RichText)
    case anchored(name: String, RichText, isEmpty: Bool)
    case atom(Atom)
    case transparent(RichText)

    public static func of(_ text: RichText) -> RichTextMeaning {
        switch text {
        case .empty: return .empty
        case let .plain(string): return .text(string)
        case let .concat(parts): return .parts(parts)
        case let .bold(inner): return .styled(.bold, inner)
        case let .italic(inner): return .styled(.italic, inner)
        case let .underline(inner): return .styled(.underline, inner)
        case let .strikethrough(inner): return .styled(.strikethrough, inner)
        case let .fixed(inner): return .styled(.fixed, inner)
        case let .marked(inner): return .styled(.marked, inner)
        case let .subscript(inner): return .styled(.subscript, inner)
        case let .superscript(inner): return .styled(.superscript, inner)
        case let .textSpoiler(inner): return .styled(.spoiler, inner)
        case let .url(inner, url, webpageId): return .linked(.url(url, webpageId: webpageId), inner)
        case let .email(inner, address): return .linked(.email(address), inner)
        case let .phone(inner, number): return .linked(.phone(number), inner)
        case let .textAutoEmail(inner): return .linked(.detectedEmail(inner.plainText), inner)
        case let .textAutoPhone(inner): return .linked(.detectedPhone(inner.plainText), inner)
        case let .textAutoUrl(inner): return .linked(.detectedURL(inner.plainText), inner)
        case let .textMention(inner): return .linked(.detectedMention(inner.plainText), inner)
        case let .textHashtag(inner): return .linked(.detectedHashtag(inner.plainText), inner)
        case let .textBotCommand(inner): return .linked(.detectedBotCommand(inner.plainText), inner)
        case let .textCashtag(inner): return .linked(.detectedCashtag(inner.plainText), inner)
        case let .textTonAddress(inner): return .linked(.tonAddress(inner.plainText), inner)
        case let .textBankCard(inner): return .linked(.bankCard, inner)
        case let .textMentionName(inner, peerId):
            return peerId > 0 && peerId < (1 << 52) ? .linked(.user(peerId), inner) : .transparent(inner)
        case let .textDate(inner, date, format): return .linked(.date(date, format: format), inner)
        case let .anchor(inner, name): return .anchored(name: name, inner, isEmpty: inner == .empty)
        case let .formula(latex): return .atom(.formula(latex: latex))
        case let .image(id, dimensions): return .atom(.image(id: id, dimensions: dimensions))
        case let .textCustomEmoji(fileId, alt): return .atom(.customEmoji(fileId: fileId, alt: alt))
        case let .textButton(button): return .atom(.button(button))
        case let .textCustom(inner, _): return .transparent(inner)
        @unknown default: return .text(text.plainText)
        }
    }
}
