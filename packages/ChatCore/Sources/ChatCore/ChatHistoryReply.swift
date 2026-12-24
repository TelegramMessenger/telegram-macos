import ChatHistoryModel
import Foundation
import InputDataUI
import LoomCore
import Postbox
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramTheme
import TelegramUtils

private enum ChatReplyAccessoryPolicy {
    enum Entry: String {
        case summary
        case references
        case checkStandaloneStory
    }

    enum Reference: String {
        case retain
        case message
        case loadingMessage
        case loadingStory
        case expiredStory
        case story
        case quote
    }

    enum ExpiredSource: String {
        case message
        case reply
    }

    private static let document = try? LoomScreenSource.bundled(id: "chat.history.reply", bundle: ChatCoreBundle.bundle).bundledDocument()
    private static let entries = table("entryChoices", count: 8) { $0.asString.flatMap(Entry.init(rawValue:)) }
    private static let messages = table("messageChoices", count: 16) { $0.asString.flatMap(Reference.init(rawValue:)) }
    private static let stories = table("storyChoices", count: 8) { $0.asString.flatMap(Reference.init(rawValue:)) }
    private static let quotes = table("quoteChoices", count: 4) { $0.asString.flatMap(Reference.init(rawValue:)) }
    private static let expired = table("expiredChoices", count: 8) { $0.isTruthy }
    static let expiredPrecedence = table("expiredPrecedence", count: 2) { $0.asString.flatMap(ExpiredSource.init(rawValue:)) }

    private static func table<Element>(_ name: String, count: Int, parse: (Value) -> Element?) -> [Element] {
        let values = document?.state.first { $0.name == name }?.initial.asList?.compactMap(parse) ?? []
        guard values.count == count else { preconditionFailure("Invalid bundled chat.history.reply table \(name)") }
        return values
    }

    static func entry(includesSummary: Bool, hasSummary: Bool, hasReference: Bool) -> Entry {
        entries[(includesSummary ? 1 : 0) | (hasSummary ? 2 : 0) | (hasReference ? 4 : 0)]
    }

    static func message(resolved: Bool, expiredStory: Bool, storyData: Bool, pending: Bool) -> Reference {
        messages[(resolved ? 1 : 0) | (expiredStory ? 2 : 0) | (storyData ? 4 : 0) | (pending ? 8 : 0)]
    }

    static func story(hasData: Bool, isAvailable: Bool, pending: Bool) -> Reference {
        stories[(hasData ? 1 : 0) | (isAvailable ? 2 : 0) | (pending ? 4 : 0)]
    }

    static func quote(hasModel: Bool, resolved: Bool) -> Reference {
        quotes[(hasModel ? 1 : 0) | (resolved ? 2 : 0)]
    }

    static func overridesWithExpired(isExpired: Bool, pending: Bool, hasData: Bool) -> Bool {
        expired[(isExpired ? 1 : 0) | (pending ? 2 : 0) | (hasData ? 4 : 0)]
    }
}

public enum ChatHistoryReply {

    public static func hasReference(_ message: Message) -> Bool {
        message.replyAttribute != nil || message.storyAttribute != nil || message.quoteAttribute != nil
    }

    public static func isExpiredStoryMessage(_ message: Message) -> Bool {
        guard message.media.count == 1, let story = message.media.first as? TelegramMediaStory else { return false }
        return !story.isMention && message.isExpiredStory
    }

    public static func make(_ message: Message, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme,
                     incoming: Bool, bubbled: Bool, hasBubble: Bool, includesSummary: Bool, usesHistoryText: Bool = false) -> ChatAccessoryModel? {
        let route = ChatReplyAccessoryPolicy.entry(includesSummary: includesSummary, hasSummary: entry.additionalData.summarize != nil,
                                                   hasReference: hasReference(message))
        if route == .checkStandaloneStory && !isExpiredStoryMessage(message) { return nil }
        let context = interaction.interactionContext
        let accessoryPresentation = {
            let background = hasBubble ? presentation.chat.bubble(incoming, bubbled).background
                : bubbled ? presentation.colors.bubbleBackground_incoming : .clear
            return presentation.chat.historyReplyPresentation(message: message, context: context, app: presentation,
                                                               incoming: incoming, bubbled: bubbled, hasBubble: hasBubble, background: background)
        }
        if route == .summary {
            return makeSummary(message.id, interaction: interaction, presentation: accessoryPresentation(), isSide: bubbled && !hasBubble, usesHistoryText: usesHistoryText)
        }
        return make(message, entry: entry, interaction: interaction, bubbled: bubbled, hasBubble: hasBubble, usesHistoryText: usesHistoryText, presentation: accessoryPresentation)
    }

    static func makeSummary(_ messageId: MessageId, interaction: ChatInteraction, presentation: ChatAccessoryPresentation, isSide: Bool, usesHistoryText: Bool) -> SummarizeReplyModel {
        let model = SummarizeReplyModel(messageId: messageId, context: interaction.interactionContext, presentation: presentation, usesHistoryText: usesHistoryText, dismiss: { [weak interaction] in
            interaction?.clearSummarize(messageId)
        })
        model.isSideAccessory = isSide
        return model
    }

    public static func make(_ message: Message, entry: ChatHistoryEntry, interaction: ChatInteraction, bubbled: Bool, hasBubble: Bool, usesHistoryText: Bool = false,
                     presentation: () -> ChatAccessoryPresentation) -> ChatAccessoryModel? {
        let context = interaction.interactionContext
        let threadId = interaction.chatLocation.threadId
        let plainHeader = interaction.mode.customChatContents != nil
        let replyTranslate = entry.additionalData.replyTranslate
        let referencesPending = context.account.viewTracker.pendingMessageReferences.hasLoadingReferences(messageId: message.id)
        let isSide = bubbled && !hasBubble

        func loading(story: Bool, quote: EngineMessageReplyQuote? = nil) -> ChatLoadingReferenceModel {
            let model = ChatLoadingReferenceModel(context: context, story: story, quote: quote, presentation: presentation(), usesHistoryText: usesHistoryText)
            model.isSideAccessory = isSide
            return model
        }

        func expired(_ storyId: StoryId) -> ExpiredStoryReplyModel {
            let model = ExpiredStoryReplyModel(message: message, storyId: storyId, bubbled: bubbled, context: context,
                                              presentation: presentation(), usesHistoryText: usesHistoryText)
            model.isSideAccessory = isSide
            return model
        }

        var replyModel: ChatAccessoryModel?
        for attribute in message.attributes {
            switch attribute {
            case let reply as ReplyMessageAttribute where !ChatMessageEligibility.hidesReply(to: reply, in: message, threadId: threadId):
                let quote = reply.isQuote ? reply.quote : nil
                let resolved = message.associatedMessages[reply.messageId]
                let story = resolved?.isExpiredStory == true ? resolved?.media.first as? TelegramMediaStory : nil
                let storyData = referencesPending && (story.map { resolved?.associatedStories[$0.storyId] != nil } ?? false)
                switch ChatReplyAccessoryPolicy.message(resolved: resolved != nil, expiredStory: story != nil,
                                                        storyData: storyData, pending: referencesPending) {
                case .message:
                    if let resolved {
                        let model = ReplyModel(message: message, replyMessageId: reply.messageId, context: context,
                                               replyMessage: resolved, quote: quote, presentation: presentation(),
                                               translate: replyTranslate, plainHeader: plainHeader, usesHistoryText: usesHistoryText)
                        model.isSideAccessory = isSide
                        replyModel = model
                    }
                case .loadingMessage:
                    replyModel = loading(story: false, quote: quote)
                case .loadingStory:
                    replyModel = loading(story: true)
                case .expiredStory:
                    if let story { replyModel = expired(story.storyId) }
                default:
                    break
                }
            case let reply as ReplyStoryAttribute:
                let associated = message.associatedStories[reply.storyId]
                let story = associated?.get(Stories.StoredItem.self)
                switch ChatReplyAccessoryPolicy.story(hasData: associated != nil, isAvailable: story != nil, pending: referencesPending) {
                case .loadingStory:
                    replyModel = loading(story: true)
                case .story:
                    if let story {
                        let model = StoryReplyModel(message: message, storyId: reply.storyId, story: story, context: context,
                                                    presentation: presentation(), usesHistoryText: usesHistoryText)
                        model.isSideAccessory = isSide
                        replyModel = model
                    }
                default:
                    break
                }
            case let reply as QuotedReplyMessageAttribute:
                let resolved = replyModel == nil ? message.replyAttribute.flatMap { message.associatedMessages[$0.messageId] } : nil
                if ChatReplyAccessoryPolicy.quote(hasModel: replyModel != nil, resolved: resolved != nil) == .quote {
                    replyModel = ReplyModel(message: message, replyMessageId: message.id, context: context, replyMessage: message,
                                            quote: reply.quote, presentation: presentation(), customHeader: reply.authorName, usesHistoryText: usesHistoryText)
                }
            default:
                break
            }
        }
        for source in ChatReplyAccessoryPolicy.expiredPrecedence {
            let storyId: StoryId?
            let isExpired: Bool
            switch source {
            case .message:
                storyId = (message.media.first as? TelegramMediaStory)?.storyId
                isExpired = storyId != nil && message.isExpiredStory
            case .reply:
                storyId = message.storyAttribute?.storyId
                isExpired = storyId != nil && message.isExpiredReplyStory
            }
            if let storyId, ChatReplyAccessoryPolicy.overridesWithExpired(isExpired: isExpired, pending: referencesPending,
                                                                           hasData: isExpired && referencesPending && message.associatedStories[storyId] != nil) {
                return expired(storyId)
            }
        }
        return replyModel
    }

    public static func open(_ message: Message, interaction: ChatInteraction) {
        if let replyAttribute = message.replyAttribute {
            if message.id.peerId == repliesPeerId, let threadMessageId = replyAttribute.threadMessageId {
                interaction.openReplyThread(threadMessageId, false, true, .comments(origin: replyAttribute.messageId))
            } else {
                interaction.focusMessageId(message.id, .init(messageId: replyAttribute.messageId, quote: replyAttribute.quote), .CenterEmpty)
            }
        } else if message.quoteAttribute != nil {
            let id = MessageId(peerId: .init(0), namespace: 0, id: 0)
            interaction.focusMessageId(id, .init(messageId: id, string: nil), .CenterEmpty)
        }
    }
}

public final class ChatCompactReply {
    public let model: ChatAccessoryModel
    private let hasBubble: Bool
    public private(set) var frame = CGRect.zero

    public init?(_ message: Message, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme,
          incoming: Bool, bubbled: Bool, hasBubble: Bool, includesSummary: Bool = false) {
        guard let model = ChatHistoryReply.make(message, entry: entry, interaction: interaction, presentation: presentation,
                                                 incoming: incoming, bubbled: bubbled, hasBubble: hasBubble, includesSummary: includesSummary, usesHistoryText: true) else { return nil }
        model.plate = ChatAccessoryPlate(metrics: ChatHistoryMetrics.current.replyLayout)
        self.model = model
        self.hasBubble = hasBubble
    }

    public var contentInset: CGFloat { model.measuredInset + ChatHistoryMetrics.defaultContentInnerInset }

    private func measure(_ facts: Value) {
        let limits = ChatAccessoryPlate.plan("measure", [facts])
        model.measureSize(limits["width"]?.asFiniteDouble ?? 0, sizeToFit: limits["fixed"]?.isTruthy != true)
        if let minimum = limits["min"]?.asFiniteDouble, model.size.width < minimum {
            model.measureSize(minimum)
        } else if let maximum = limits["max"]?.asFiniteDouble, model.size.width > maximum {
            model.measureSize(maximum)
        }
    }

    public func measureBubble(blockWidth: CGFloat, fillWidth: CGFloat = 0, fullBleed: Bool = false) {
        measure(["mode": .string("bubble"), "width": .double(blockWidth), "fill": .double(fillWidth),
                 "full": .bool(fullBleed), "inner": .double(ChatCompactRowGeometry.innerInset)])
    }

    public func measureList(blockWidth: CGFloat, contentWidth: CGFloat) {
        measure(["mode": .string("list"), "width": .double(blockWidth), "fill": .double(contentWidth)])
    }

    public func measureSide(width: CGFloat, content: CGRect, incoming: Bool, sideAction: Bool = false) {
        measure(["mode": .string("side"), "width": .double(width), "x": .double(content.minX), "w": .double(content.width),
                 "incoming": .bool(incoming), "action": .bool(sideAction), "padding": .double(ChatCompactRowGeometry.bubbleInset),
                 "left": .double(ChatCompactRowGeometry.leftInset), "right": .double(ChatCompactRowGeometry.rightInset)])
    }

    public func place(content: CGRect, incoming: Bool, bubbled: Bool, headerHeight: CGFloat,
               top: CGFloat, elementsInset: CGFloat = 0, sideAction: Bool = false) {
        let facts: Value = ["x": .double(content.minX), "w": .double(content.width), "size": ChatHistoryStatus.size(model.size),
                            "incoming": .bool(incoming), "action": .bool(sideAction), "bubbled": .bool(bubbled),
                            "header": .double(headerHeight), "bubble": .bool(hasBubble), "top": .double(top),
                            "inner": .double(ChatHistoryMetrics.defaultContentInnerInset), "inset": .double(elementsInset)]
        frame = ChatHistoryStatus.rect(.record(ChatAccessoryPlate.plan("frame", [facts]))) ?? .zero
    }

    public static func activate(_ row: ChatHistoryMessageRow, model: ChatAccessoryModel) {
        guard let message = row.message, row.chatInteraction.presentation.selectionState == nil else { return }
        if let summary = model as? SummarizeReplyModel {
            summary.dismiss()
        } else if model is ExpiredStoryReplyModel {
            LoomAppUI.toast(L.chat.replyExpiredStoryError, for: row.context.window)
        } else if model is StoryReplyModel, let attribute = message.storyAttribute {
            row.chatInteraction.openStory(message.id, attribute.storyId)
        } else {
            row.chatInteraction.focusInputField()
            ChatHistoryReply.open(message, interaction: row.chatInteraction)
        }
    }
}
