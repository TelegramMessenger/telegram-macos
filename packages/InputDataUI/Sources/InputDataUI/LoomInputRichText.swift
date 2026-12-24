import InputView
import LoomCore
import Postbox
import TelegramCore

public enum LoomInputRichText {
    public static func records(_ attributes: [ChatTextInputAttribute]) -> Value { .list(attributes.sorted().compactMap(record)) }

    public static func records(_ entities: [MessageTextEntity], associatedMedia: [MediaId: Media] = [:]) -> Value {
        records(chatTextAttributes(from: TextEntitiesMessageAttribute(entities: entities), associatedMedia: associatedMedia))
    }

    public static func displayRecords(_ entities: [MessageTextEntity]) -> Value {
        .list(entities.compactMap { entity in
            guard entity.range.lowerBound >= 0, !entity.range.isEmpty, let (type, extra) = displayKind(entity.type) else { return nil }
            return makeRecord(type, entity.range, extra)
        })
    }

    private static func makeRecord(_ type: String, _ range: Range<Int>, _ extra: [String: Value] = [:]) -> Value {
        var fields: [String: Value] = ["type": .string(type), "offset": .int(range.lowerBound), "length": .int(range.count)]
        for (key, value) in extra { fields[key] = value }
        return .record(fields)
    }

    private static func displayKind(_ type: MessageTextEntityType) -> (String, [String: Value])? {
        switch type {
        case .Bold: ("bold", [:])
        case .Italic: ("italic", [:])
        case .Underline: ("underline", [:])
        case .Strikethrough: ("strikethrough", [:])
        case .Spoiler: ("spoiler", [:])
        case .Code: ("code", [:])
        case let .Pre(language): ("pre", language.map { ["language": .string($0)] } ?? [:])
        case .Url: ("url", [:])
        case let .TextUrl(url): ("textUrl", ["url": .string(url)])
        case .Mention: ("mention", [:])
        case let .TextMention(peerId): ("textMention", ["peer": .string(String(peerId.toInt64()))])
        case .Hashtag: ("hashtag", [:])
        case .BotCommand: ("botCommand", [:])
        case .Email: ("email", [:])
        case .PhoneNumber: ("phone", [:])
        case .BankCard: ("bankCard", [:])
        case .TonAddress: ("tonAddress", [:])
        case let .BlockQuote(collapsed): ("quote", collapsed ? ["collapsed": .bool(true)] : [:])
        case let .CustomEmoji(_, fileId): ("customEmoji", ["fileId": .string(String(fileId))])
        case let .FormattedDate(_, date): ("date", ["date": .int(Int(date))])
        case .Unknown, .Custom: nil
        }
    }

    public static func attributes(_ value: Value?) -> [ChatTextInputAttribute] {
        guard case let .list(items)? = value else { return [] }
        return items.compactMap(attribute)
    }

    public static func state(_ text: String, _ entities: Value?) -> ChatTextInputState {
        let length = text.utf16.count
        return ChatTextInputState(inputText: text, selectionRange: length ..< length, attributes: attributes(entities).filter { $0.range.lowerBound >= 0 && $0.range.upperBound <= length && !$0.range.isEmpty })
    }

    public static func messageEntities(_ text: String, _ entities: Value?) -> [MessageTextEntity] { state(text, entities).messageTextEntities() }

    private static func record(_ attribute: ChatTextInputAttribute) -> Value? {
        switch attribute {
        case let .bold(r): makeRecord("bold", r)
        case let .italic(r): makeRecord("italic", r)
        case let .strikethrough(r): makeRecord("strikethrough", r)
        case let .underline(r): makeRecord("underline", r)
        case let .spoiler(r): makeRecord("spoiler", r)
        case let .code(r): makeRecord("code", r)
        case let .pre(r, language): makeRecord("pre", r, language.map { ["language": .string($0)] } ?? [:])
        case let .uid(r, peer): makeRecord("mention", r, ["peer": .string(String(peer))])
        case let .url(r, url): makeRecord("url", r, ["url": .string(url)])
        case let .animated(r, text, fileId, _, _): makeRecord("customEmoji", r, ["text": .string(text), "fileId": .string(String(fileId))])
        case let .quote(r, collapsed): makeRecord("quote", r, collapsed ? ["collapsed": .bool(true)] : [:])
        case let .date(r, date, format): makeRecord("date", r, ["date": .int(Int(date)), "dateFormat": .int(Int(format?.rawValue ?? 0))])
        case .analyticsExcluded: nil
        }
    }

    private static func attribute(_ value: Value) -> ChatTextInputAttribute? {
        guard case let .record(fields) = value, let type = fields["type"]?.asString, let offset = fields["offset"]?.asInt, let length = fields["length"]?.asInt, offset >= 0, length > 0 else { return nil }
        let r = offset ..< offset + length
        switch type {
        case "bold": return .bold(r)
        case "italic": return .italic(r)
        case "strikethrough": return .strikethrough(r)
        case "underline": return .underline(r)
        case "spoiler": return .spoiler(r)
        case "code", "monospace": return .code(r)
        case "pre": return .pre(r, fields["language"]?.asString)
        case "mention": return fields["peer"]?.asString.flatMap(Int64.init).map { .uid(r, $0) }
        case "url": return fields["url"]?.asString.map { .url(r, $0) }
        case "customEmoji": return fields["fileId"]?.asString.flatMap(Int64.init).map { .animated(r, fields["text"]?.asString ?? "", $0, nil, nil) }
        case "quote": return .quote(r, fields["collapsed"]?.isTruthy ?? false)
        case "date":
            let format = fields["dateFormat"]?.asInt.flatMap(Int32.init(exactly:)).map(MessageTextEntityType.DateTimeFormat.init(stored:)) ?? .dateAndTime
            return fields["date"]?.asInt.flatMap(Int32.init(exactly:)).map { .date(r, $0, format: format) }
        default: return nil
        }
    }
}
