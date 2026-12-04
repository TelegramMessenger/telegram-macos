import Cocoa
import ChatHistoryModel
import Localization
import Postbox
import TelegramContext
import TelegramCore
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils
import TGUIKit

enum ChatHistoryReply {
    #if LOOM_BENCH
    private static let usesLegacyModel = ProcessInfo.processInfo.environment["SCREENLAB_NO_COMPACT"] != nil
    #endif

    static func acceptsCompact(_ attribute: MessageAttribute) -> Bool {
        #if LOOM_BENCH
        guard !usesLegacyModel else { return false }
        #endif
        return isAttribute(attribute)
    }

    static func isAttribute(_ attribute: MessageAttribute) -> Bool {
        attribute is ReplyMessageAttribute || attribute is ReplyStoryAttribute || attribute is QuotedReplyMessageAttribute
    }

    static func hasReference(_ message: Message) -> Bool {
        message.replyAttribute != nil || message.storyAttribute != nil || message.quoteAttribute != nil
    }

    static func isExpiredStoryMessage(_ message: Message) -> Bool {
        guard message.media.count == 1, let story = message.media.first as? TelegramMediaStory else { return false }
        return !story.isMention && message.isExpiredStory
    }

    static func make(_ message: Message, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme,
                     incoming: Bool, bubbled: Bool, hasBubble: Bool, includesSummary: Bool) -> ChatAccessoryModel? {
        let hasSummary = includesSummary && entry.additionalData.summarize != nil
        guard hasReference(message) || hasSummary || isExpiredStoryMessage(message) else { return nil }
        let context = interaction.interactionContext
        let accessoryPresentation = {
            let background = hasBubble ? presentation.chat.backgroundColor(incoming, bubbled)
                : bubbled ? presentation.colors.bubbleBackground_incoming : .clear
            return presentation.chat.historyReplyPresentation(message: message, context: context, app: presentation,
                                                               incoming: incoming, bubbled: bubbled, hasBubble: hasBubble, background: background)
        }
        if hasSummary {
            return makeSummary(message.id, interaction: interaction, presentation: accessoryPresentation(), isSide: bubbled && !hasBubble)
        }
        return make(message, entry: entry, interaction: interaction, bubbled: bubbled, hasBubble: hasBubble, presentation: accessoryPresentation)
    }

    static func makeSummary(_ messageId: MessageId, interaction: ChatInteraction, presentation: ChatAccessoryPresentation, isSide: Bool) -> SummarizeReplyModel {
        let model = SummarizeReplyModel(messageId: messageId, context: interaction.interactionContext, presentation: presentation, dismiss: { [weak interaction] in
            interaction?.clearSummarize(messageId)
        })
        model.isSideAccessory = isSide
        return model
    }

    static func make(_ message: Message, entry: ChatHistoryEntry, interaction: ChatInteraction, bubbled: Bool, hasBubble: Bool,
                     presentation: () -> ChatAccessoryPresentation) -> ChatAccessoryModel? {
        let context = interaction.interactionContext
        let threadId = interaction.chatLocation.threadId
        let plainHeader = interaction.mode.customChatContents != nil
        let replyTranslate = entry.additionalData.replyTranslate
        let referencesPending = context.account.viewTracker.pendingMessageReferences.hasLoadingReferences(messageId: message.id)
        let isSide = bubbled && !hasBubble
        var replyModel: ChatAccessoryModel?
        for attribute in message.attributes {
            if let attribute = attribute as? ReplyMessageAttribute, !ChatMessageEligibility.hidesReply(to: attribute, in: message, threadId: threadId) {
                let quote = attribute.isQuote ? attribute.quote : nil
                if let resolved = message.associatedMessages[attribute.messageId] {
                    if resolved.isExpiredStory, let story = resolved.media.first as? TelegramMediaStory {
                        if resolved.associatedStories[story.storyId] == nil, referencesPending {
                            replyModel = ChatLoadingReferenceModel(context: context, story: true, presentation: presentation())
                        } else {
                            replyModel = ExpiredStoryReplyModel(message: message, storyId: story.storyId, bubbled: bubbled,
                                                               context: context, presentation: presentation())
                        }
                    } else {
                        replyModel = ReplyModel(message: message, replyMessageId: attribute.messageId, context: context,
                                                replyMessage: resolved, quote: quote,
                                                presentation: presentation(), translate: replyTranslate, plainHeader: plainHeader)
                    }
                    replyModel?.isSideAccessory = isSide
                } else if referencesPending {
                    replyModel = ChatLoadingReferenceModel(context: context, story: false, quote: quote, presentation: presentation())
                    replyModel?.isSideAccessory = isSide
                }
            }
            if let attribute = attribute as? ReplyStoryAttribute {
                if message.associatedStories[attribute.storyId] == nil, referencesPending {
                    replyModel = ChatLoadingReferenceModel(context: context, story: true, presentation: presentation())
                    replyModel?.isSideAccessory = isSide
                } else if let story = message.associatedStories[attribute.storyId]?.get(Stories.StoredItem.self) {
                    replyModel = StoryReplyModel(message: message, storyId: attribute.storyId, story: story, context: context, presentation: presentation())
                    replyModel?.isSideAccessory = isSide
                }
            }
            if let attribute = attribute as? QuotedReplyMessageAttribute, replyModel == nil {
                let resolved = message.replyAttribute.flatMap { message.associatedMessages[$0.messageId] }
                if resolved == nil {
                    replyModel = ReplyModel(message: message, replyMessageId: message.id, context: context, replyMessage: message,
                                            quote: attribute.quote, presentation: presentation(), customHeader: attribute.authorName)
                }
            }
        }
        if let story = message.media.first as? TelegramMediaStory, message.isExpiredStory, !(referencesPending && message.associatedStories[story.storyId] == nil) {
            replyModel = ExpiredStoryReplyModel(message: message, storyId: story.storyId, bubbled: bubbled, context: context, presentation: presentation())
            replyModel?.isSideAccessory = isSide
        } else if let storyReply = message.storyAttribute, message.isExpiredReplyStory, !(referencesPending && message.associatedStories[storyReply.storyId] == nil) {
            replyModel = ExpiredStoryReplyModel(message: message, storyId: storyReply.storyId, bubbled: bubbled, context: context, presentation: presentation())
            replyModel?.isSideAccessory = isSide
        }
        return replyModel
    }

    static func open(_ message: Message, interaction: ChatInteraction) {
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

final class ChatCompactReply {
    let model: ChatAccessoryModel
    private let hasBubble: Bool
    private(set) var frame = CGRect.zero

    init?(_ message: Message, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme,
          incoming: Bool, bubbled: Bool, hasBubble: Bool, includesSummary: Bool = false) {
        guard let model = ChatHistoryReply.make(message, entry: entry, interaction: interaction, presentation: presentation,
                                                 incoming: incoming, bubbled: bubbled, hasBubble: hasBubble, includesSummary: includesSummary) else { return nil }
        self.model = model
        self.hasBubble = hasBubble
    }

    var contentInset: CGFloat { max(34, model.size.height) + ChatHistoryMetrics.defaultContentInnerInset + 1 }

    func measureBubble(blockWidth: CGFloat, fillWidth: CGFloat = 0, fullBleed: Bool = false) {
        if !fullBleed {
            model.measureSize(max(blockWidth - ChatCompactRowGeometry.innerInset, 200), sizeToFit: true)
        }
        if fullBleed || model.size.width < fillWidth {
            model.measureSize(fillWidth, sizeToFit: false)
        }
    }

    func measureList(blockWidth: CGFloat, contentWidth: CGFloat) {
        model.measureSize(blockWidth, sizeToFit: true)
        if model.size.width < contentWidth {
            model.measureSize(contentWidth, sizeToFit: false)
        }
    }

    func measureSide(width: CGFloat, content: CGRect, incoming: Bool, sideAction: Bool = false) {
        let center = ChatRowGeometry.sideAccessoryFrame(.init(contentFrame: content, size: .zero, offset: 0, elementsInset: 0,
                                                               isOnSide: true, isIncoming: incoming, hasSideAction: sideAction))
        let available = max(1, incoming ? width - ChatCompactRowGeometry.rightInset - center.minX : center.maxX - ChatCompactRowGeometry.leftInset)
        let preferred = content.width == 0 ? 200 : content.width - ChatCompactRowGeometry.bubbleInset * 2
        model.measureSize(min(preferred, available), sizeToFit: true)
        if model.size.width > available {
            model.measureSize(available, sizeToFit: false)
        }
    }

    func place(content: CGRect, incoming: Bool, bubbled: Bool, headerHeight: CGFloat,
               top: CGFloat, elementsInset: CGFloat = 0, sideAction: Bool = false) {
        let topInset: CGFloat = bubbled ? (headerHeight > 0 ? -2 : 3) : 0
        let header = headerHeight > 0 ? headerHeight + ChatHistoryMetrics.defaultContentInnerInset : 0
        frame = ChatRowGeometry.sideAccessoryFrame(.init(contentFrame: content, size: model.size, offset: top + topInset + header,
                                                          elementsInset: elementsInset, isOnSide: bubbled && !hasBubble,
                                                          isIncoming: incoming, hasSideAction: sideAction))
    }

    static func activate(_ row: ChatHistoryMessageRow, model: ChatAccessoryModel) {
        guard let message = row.message, row.chatInteraction.presentation.selectionState == nil else { return }
        if let summary = model as? SummarizeReplyModel {
            summary.dismiss()
        } else if model is ExpiredStoryReplyModel {
            showModalText(for: row.context.window, text: L.chat.replyExpiredStoryError)
        } else if model is StoryReplyModel, let attribute = message.storyAttribute {
            row.chatInteraction.openStory(message.id, attribute.storyId)
        } else {
            row.chatInteraction.focusInputField()
            ChatHistoryReply.open(message, interaction: row.chatInteraction)
        }
    }
}
