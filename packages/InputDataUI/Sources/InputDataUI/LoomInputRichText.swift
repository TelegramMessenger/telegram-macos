import InputView
import LoomCore
import Postbox
import TelegramCore

public enum LoomInputRichText {
    public static func records(_ attributes: [ChatTextInputAttribute]) -> Value {
        .list(attributes.sorted().compactMap(record))
    }

    public static func records(_ entities: [MessageTextEntity], associatedMedia: [MediaId: Media] = [:]) -> Value {
        records(chatTextAttributes(from: TextEntitiesMessageAttribute(entities: entities), associatedMedia: associatedMedia))
    }

    public static func attributes(_ value: Value?) -> [ChatTextInputAttribute] {
        guard case let .list(items)? = value else { return [] }
        return items.compactMap(attribute)
    }

    public static func state(_ text: String, _ entities: Value?) -> ChatTextInputState {
        let length = text.utf16.count
        let attributes = self.attributes(entities).filter { $0.range.lowerBound >= 0 && $0.range.upperBound <= length && !$0.range.isEmpty }
        return ChatTextInputState(inputText: text, selectionRange: length ..< length, attributes: attributes)
    }

    public static func messageEntities(_ text: String, _ entities: Value?) -> [MessageTextEntity] {
        state(text, entities).messageTextEntities()
    }

    private static func record(_ attribute: ChatTextInputAttribute) -> Value? {
        func make(_ type: String, _ range: Range<Int>, _ extra: [String: Value] = [:]) -> Value {
            var fields: [String: Value] = ["type": .string(type), "offset": .int(range.lowerBound), "length": .int(range.count)]
            for (key, value) in extra { fields[key] = value }
            return .record(fields)
        }
        switch attribute {
        case let .bold(r): return make("bold", r)
        case let .italic(r): return make("italic", r)
        case let .strikethrough(r): return make("strikethrough", r)
        case let .underline(r): return make("underline", r)
        case let .spoiler(r): return make("spoiler", r)
        case let .code(r): return make("code", r)
        case let .pre(r, language): return make("pre", r, language.map { ["language": .string($0)] } ?? [:])
        case let .uid(r, peer): return make("mention", r, ["peer": .string(String(peer))])
        case let .url(r, url): return make("url", r, ["url": .string(url)])
        case let .animated(r, text, fileId, _, _): return make("customEmoji", r, ["text": .string(text), "fileId": .string(String(fileId))])
        case let .quote(r, collapsed): return make("quote", r, collapsed ? ["collapsed": .bool(true)] : [:])
        case let .date(r, date): return make("date", r, ["date": .int(Int(date))])
        case .analyticsExcluded: return nil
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
        case "customEmoji":
            guard let fileId = fields["fileId"]?.asString.flatMap(Int64.init) else { return nil }
            return .animated(r, fields["text"]?.asString ?? "", fileId, nil, nil)
        case "quote": return .quote(r, fields["collapsed"]?.isTruthy ?? false)
        case "date": return fields["date"]?.asInt.flatMap(Int32.init(exactly:)).map { .date(r, $0) }
        default: return nil
        }
    }
}
