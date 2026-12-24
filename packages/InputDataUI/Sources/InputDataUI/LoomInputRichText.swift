import LoomCore
import Postbox
import TelegramCore

public enum LoomInputRichText {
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
}
