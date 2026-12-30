import ChatCore
import ChatModeTypes
import Foundation
import HiddenChats
import LoomCore
import TelegramCore
import TelegramUtils

extension EngineRawMessage {
    var hidesCaption: Bool { containsSecretMedia || media.contains { $0 is TelegramMediaExpiredContent } }
}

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

    let message: EngineRawMessage
    private let author: String
    private let forwardAuthor: String?
    private let timestamp: TimeInterval?
    private let reply: Reply?

    init(_ message: EngineRawMessage, timeDifference: TimeInterval, threadId: Int64?, cachedData: EngineCachedPeerData? = nil) {
        self.message = message
        author = message.effectiveAuthor?.displayTitle ?? ""
        forwardAuthor = message.forwardInfo?.authorTitle
        timestamp = message.timestamp == scheduleWhenOnlineTimestamp ? nil : TimeInterval(message.timestamp) - timeDifference
        if let attribute = message.replyAttribute, let replied = message.associatedMessages[attribute.messageId],
           !ChatMessageEligibility.hidesReply(to: attribute, in: EngineMessage(message), threadId: threadId) {
            let quote = attribute.isQuote ? attribute.quote : nil
            let firstLine: String?
            let replyCachedData = replied.id.peerId == message.id.peerId ? cachedData : nil
            if replied.hidesCaption || replied.isCopyProtected(cachedData: replyCachedData) {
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

    static func transcript(_ messages: [EngineRawMessage], for chatInteraction: ChatInteraction) -> String? {
        let context = chatInteraction.interactionContext
        let shown = chatInteraction.hiddenChatsFloor.map { floor in
            messages.map { HiddenChatsContext.context(for: context.account).withoutHiddenReply($0, floor: floor) }
        }
        return transcript(shown ?? messages, timeDifference: context.timeDifference, threadId: chatInteraction.chatLocation.threadId, cachedData: chatInteraction.presentation.cachedData)
    }

    static func transcript(_ messages: [EngineRawMessage], timeDifference: TimeInterval, threadId: Int64?, cachedData: EngineCachedPeerData? = nil) -> String? {
        guard !messages.isEmpty else { return nil }
        let headers = messages.map { ChatSelectionCopyHeader($0, timeDifference: timeDifference, threadId: threadId, cachedData: cachedData).value }
        let plan = request("selectedMessages", [.list(headers)])
        guard plan.count == messages.count else { return nil }
        var transcript = ""
        for (prefix, message) in zip(plan, messages) {
            guard let prefix = prefix.asString else { return nil }
            transcript += prefix
            let message = message.hidesCaption ? message.withUpdatedText("").withUpdatedAttributes(message.attributes.filter { !($0 is TextEntitiesMessageAttribute) }) : message
            let text = pullText(from: message, showsSpoilers: true)
            transcript += text.string as String
            if !message.text.isEmpty,
               pullText(from: message.withUpdatedText("").withUpdatedAttributes([])).string == text.string {
                transcript += "\n" + text.justSpoiled
            }
        }
        return transcript
    }
}
