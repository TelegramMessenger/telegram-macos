import ChatCore
import ChatModeTypes
import Foundation
import LoomCore
import Postbox
import TelegramCore
import TelegramUtils

struct ChatSelectionCopyHeader {
    private struct Reply {
        let author: String
        let forwardAuthor: String?
        let isQuote: Bool
        let firstLine: String?

        var value: Value {
            .record(LoomRecord([
                "author": .string(author), "forwardAuthor": forwardAuthor.map(Value.string) ?? .null,
                "quote": .bool(isQuote), "firstLine": firstLine.map(Value.string) ?? .null
            ]))
        }
    }

    private let author: String
    private let forwardAuthor: String?
    private let timestamp: TimeInterval?
    private let reply: Reply?

    init(_ message: Message, timeDifference: TimeInterval, threadId: Int64?) {
        author = message.effectiveAuthor?.displayTitle ?? ""
        forwardAuthor = message.forwardInfo?.authorTitle
        timestamp = message.timestamp == scheduleWhenOnlineTimestamp ? nil : TimeInterval(message.timestamp) - timeDifference
        if let attribute = message.replyAttribute, let replied = message.associatedMessages[attribute.messageId],
           !ChatMessageEligibility.hidesReply(to: attribute, in: message, threadId: threadId) {
            let quote = attribute.isQuote ? attribute.quote : nil
            let firstLine: String?
            if replied.isCopyProtected(cachedData: nil) {
                firstLine = nil
            } else {
                let text = quote.map { messageReplyQuoteText($0).text } ?? (pullText(from: replied).string as String)
                firstLine = text.split(maxSplits: 1, whereSeparator: \.isNewline).first.map(String.init)
            }
            reply = Reply(author: replied.effectiveAuthor?.displayTitle ?? "", forwardAuthor: replied.forwardInfo?.authorTitle,
                          isQuote: quote != nil, firstLine: firstLine)
        } else {
            reply = nil
        }
    }

    var value: Value {
        .record(LoomRecord([
            "author": .string(author), "forwardAuthor": forwardAuthor.map(Value.string) ?? .null,
            "date": timestamp.map { .int(Int($0)) } ?? .null,
            "reply": reply?.value ?? .null
        ]))
    }
}

enum ChatSelectionCopyLoom {
    private static let document = ChatPresentationDocument("chat.history.copy", bundle: .module)

    static func request(_ event: String, _ arguments: [Value]) -> [Value] {
        document.value(event, arguments, slot: "output")?.asList ?? []
    }

    static func transcript(_ messages: [Message], timeDifference: TimeInterval, threadId: Int64?) -> String? {
        guard !messages.isEmpty else { return nil }
        let headers = messages.map { ChatSelectionCopyHeader($0, timeDifference: timeDifference, threadId: threadId).value }
        let plan = request("selectedMessages", [.list(headers)])
        guard plan.count == messages.count else { return nil }
        var transcript = ""
        for (prefix, message) in zip(plan, messages) {
            guard let prefix = prefix.asString else { return nil }
            transcript += prefix
            transcript += pullText(from: message, showsSpoilers: true).string as String
        }
        return transcript
    }
}
