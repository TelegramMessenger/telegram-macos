#if DEBUG || LOOM_BENCH
import Cocoa
import Postbox
import TelegramCore

extension ChatBubbleCorpus {
    public static let richEmojiFileId: Int64 = 5_368_324_170_671_202_286

    public static func richText(_ i: Int32) -> String {
        switch position(i) {
        case 0: return "Spoiler \(i): the secret word stays hidden"
        case 1: return "Quote \(i)\nA short quoted line under the reply"
        case 2: return "Long quote \(i)\n" + (1 ... 6).map { "Collapsible line \($0) of the quote" }.joined(separator: "\n")
        case 3: return "Code \(i)\nlet answer = \(i)\nprint(answer)"
        case 4: return "Emoji \(i) 😀 inline"
        case 5: return "Quoted spoiler \(i) inside a block"
        case 6: return "Pre \(i)\nplain preformatted block"
        case 7: return "שלום \(i) עולם ומלואו"
        case 8: return "Expanded quote \(i)\n" + (1 ... 5).map { "Open line \($0) of the quote" }.joined(separator: "\n")
        case 9: return "Protected \(i) with code inside\nlet protected = \(i)"
        case 10: return "Self-destructing \(i)\n" + (1 ... 5).map { "Revealed line \($0) of the quote" }.joined(separator: "\n")
        case 11: return "Run make \(i) to build\nmake all -j8"
        default: return text(i)
        }
    }

    public static func richEntities(_ i: Int32, text: String) -> [MessageTextEntity] {
        let string = text as NSString
        func range(_ needle: String) -> Range<Int>? {
            let found = string.range(of: needle)
            return found.location == NSNotFound ? nil : found.location ..< NSMaxRange(found)
        }
        func tail(after needle: String) -> Range<Int>? {
            let found = string.range(of: needle)
            guard found.location != NSNotFound, NSMaxRange(found) + 1 < string.length else { return nil }
            return NSMaxRange(found) + 1 ..< string.length
        }
        var result = entities(text)
        func add(_ range: Range<Int>?, _ type: MessageTextEntityType) {
            if let range { result.append(MessageTextEntity(range: range, type: type)) }
        }
        switch position(i) {
        case 0: add(range("secret word"), .Spoiler)
        case 1: add(tail(after: "Quote \(i)"), .BlockQuote(isCollapsed: false))
        case 2: add(tail(after: "Long quote \(i)"), .BlockQuote(isCollapsed: true))
        case 3: add(tail(after: "Code \(i)"), .Pre(language: "swift"))
        case 4: add(range("😀"), .CustomEmoji(stickerPack: nil, fileId: richEmojiFileId))
        case 5:
            add(0 ..< string.length, .BlockQuote(isCollapsed: false))
            add(range("spoiler"), .Spoiler)
        case 6: add(tail(after: "Pre \(i)"), .Pre(language: nil))
        case 7: add(0 ..< string.length, .BlockQuote(isCollapsed: false))
        case 8: add(tail(after: "Expanded quote \(i)"), .BlockQuote(isCollapsed: true))
        case 9:
            add(range("code"), .Code)
            add(tail(after: "code inside"), .Pre(language: "swift"))
        case 10: add(tail(after: "Self-destructing \(i)"), .BlockQuote(isCollapsed: true))
        case 11:
            add(range("make"), .Code)
            add(tail(after: "to build"), .Pre(language: "bash"))
        default: break
        }
        return result.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }

    public static func isProtected(_ i: Int32, family: Family) -> Bool {
        family == .richtext && position(i) == 9
    }

    public static func autoremove(_ i: Int32, family: Family) -> [MessageAttribute] {
        guard family == .richtext, position(i) == 10 else { return [] }
        return [AutoremoveTimeoutMessageAttribute(timeout: 86_400, countdownBeginTime: timestamp(i))]
    }

    public static func revealedQuote(_ i: Int32, family: Family) -> Int? {
        family == .richtext && [8, 10].contains(position(i)) ? 1 : nil
    }
}
#endif
