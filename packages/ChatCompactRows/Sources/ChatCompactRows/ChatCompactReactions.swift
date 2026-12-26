import ChatCore
import AppAnalytics
import ChatHistoryModel
import Postbox
import InputDataUI
import TelegramContext
import TelegramCore
import TelegramTheme

public protocol ChatReactionsRow: AnyObject {
    var reactionsLayout: ChatReactionsLayout? { get }
}

public enum ChatCompactReactions {
    public static func layout(_ message: Message, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme,
                              isIncoming: Bool, isList: Bool, isOutOfBounds: Bool = false) -> ChatReactionsLayout? {
        layout(message, entry: entry, interaction: interaction, presentation: presentation, isIncoming: isIncoming, isList: isList,
               isOutOfBounds: isOutOfBounds) { [weak interaction] in
            guard let interaction else { return false }
            return message.peers[message.id.peerId] != nil && !interaction.isPeerSavedMessages && message.adAttribute == nil && !ChatMessageEligibility.isUnsupported(message)
        }
    }

    public static func layout(_ message: Message, entry: ChatHistoryEntry, interaction chatInteraction: ChatInteraction, presentation: TelegramPresentationTheme,
                       isIncoming: Bool, isList: Bool, isOutOfBounds: Bool = false, canApply: @escaping () -> Bool) -> ChatReactionsLayout? {
        let context = chatInteraction.interactionContext
        guard !message.isScheduledMessage,
              !chatInteraction.isLogInteraction, !entry.isFakeMessage, !chatInteraction.isPeerSavedMessages,
              let reactions = message.effectiveReactions(context.peerId, isTags: context.peerId == chatInteraction.peerId),
              !reactions.reactions.isEmpty, let available = context.reactions.available else { return nil }
        let currentTag: MessageReaction.Reaction?
        if case let .customTag(buffer, _) = chatInteraction.presentation.searchMode.tag {
            currentTag = ReactionsMessageAttribute.reactionFromMessageTag(tag: buffer)
        } else {
            currentTag = nil
        }
        let permission = ChatHistoryRowActions.reactionPermission(for: message, interaction: chatInteraction)
        let reactionMessageAction = ChatHistoryRowActions.reactionMessageAction(for: message.id, interaction: chatInteraction, canApplyReaction: { canApply() && permission() })
        let origin = message.containsSecretMedia ? Analytics.shared.unresolvedContext() : chatInteraction.captureAnalyticsContext(sourcePeerId: message.id.peerId)
        let layout = ChatReactionsLayout(context: context, message: message, available: available,
                                   savedMessageTags: entry.additionalData.savedMessageTags, engine: context.reactions, theme: presentation,
                                   renderType: isList ? .list : .bubble, currentTag: currentTag, isIncoming: isIncoming, isOutOfBounds: isOutOfBounds,
                                   hasWallpaper: presentation.hasWallpaper,
                                   canSendReactions: permission, sendStars: {
            reactionMessageAction { current in
                context.reactions.sendStarsReaction(current.id, count: 1)
            }
        }, openInfo: { peerId in
            ChatHistoryUIHooks.shared.pushReactionPeerInfoObserved(context, peerId, message.id, analyticsContext: origin)
        }, runEffect: { [weak chatInteraction] value, isLarge in
            chatInteraction?.runReactionEffect(value, message.id, isLarge)
        }, tagAction: { [weak chatInteraction] reaction in
            if !context.isPremium {
                let origin = Analytics.shared.captureContext(engine: context.engine, peerId: message.id.peerId, inherited: origin)
                let presentation = origin.beginPresentation()
                defer { presentation.end() }
                context.showPremium(.saved_tags, features: true, analyticsContext: origin)
            } else {
                chatInteraction?.setLocationTag(.customTag(ReactionsMessageAttribute.messageTag(reaction: reaction), nil))
            }
        }, starReact: {
            reactionMessageAction { current in
                if let controller = LoomScreens.modal("stars.reaction", context: context, native: ["message": current]) {
                    LoomScreens.present(controller, for: context.window)
                }
            }
        }, reactionsDisabled: { [weak chatInteraction] in
            chatInteraction?.showRestrictionToast(L.chat.sendReactionRestricted)
        }, analyticsContext: origin, isReadOnly: chatInteraction.mode == .preview)
        return layout.reactions.isEmpty ? nil : layout
    }
}
