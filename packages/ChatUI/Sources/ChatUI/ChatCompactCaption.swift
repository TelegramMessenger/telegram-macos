import Cocoa
import ChatHistoryModel
import InlineStickerLayer
import InputTextView
import MessageUtils
import Postbox
import TelegramCore
import TelegramMediaUtils
import TelegramTheme
import TGUIKit

enum ChatCompactCaption {
    static func supports(_ attribute: TextEntitiesMessageAttribute, rich: Bool = false) -> Bool {
        attribute.entities.allSatisfy { ChatCompactTextEntry.inline($0.type) || (rich && richEntity($0.type)) }
    }

    static func richEntity(_ type: MessageTextEntityType) -> Bool {
        switch type {
        case .CustomEmoji, .Spoiler, .Code, .Pre, .BlockQuote:
            return true
        default:
            return false
        }
    }

    struct Rich {
        let selectText: NSColor
        let strokeLinks: Bool
        let mayItems: Bool
        let spoilerColor: NSColor
        let spoilerRevealed: Bool

        static func make(_ caption: NSAttributedString?, message: Message, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme,
                         incoming: Bool, bubbled: Bool) -> Rich? {
            let entities = ChatCompactTextEntry.replacementText(message, entry: entry)?.entities ?? message.textEntitiesAttribute?.entities ?? []
            guard caption != nil, entities.contains(where: { richEntity($0.type) }) else { return nil }
            let chat = presentation.chat
            return Rich(selectText: chat.selectText(incoming, bubbled), strokeLinks: chat.strokeLinks(incoming, bubbled),
                        mayItems: !message.isCopyProtected(cachedData: interaction.presentation.cachedData),
                        spoilerColor: bubbled ? chat.grayText(incoming, true) : chat.textColor(incoming, false),
                        spoilerRevealed: interaction.presentation.interfaceState.revealedSpoilers.contains(message.id))
        }

        func body(_ caption: NSAttributedString, width: CGFloat) -> ChatCompactRichBody? {
            ChatCompactRichBody(caption, width: width, selectText: selectText, strokeLinks: strokeLinks, mayItems: mayItems,
                                spoilerColor: spoilerColor, spoilerRevealed: spoilerRevealed)
        }
    }

    static func string(_ message: Message, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme,
                       incoming: Bool, bubbled: Bool, video: TelegramMediaFile? = nil, timecode: @escaping (Double?) -> Void = { _ in }) -> NSAttributedString {
        let replacement = ChatCompactTextEntry.replacementText(message, entry: entry)
        let text = replacement?.text ?? message.text
        let entities = replacement?.entities ?? message.textEntitiesAttribute?.entities ?? []
        let mediaDuration = video.flatMap { $0.isVideo && !$0.isAnimated ? $0.duration : nil }
        guard !entities.isEmpty || mediaDuration != nil else {
            return .initialize(string: text, color: presentation.chat.textColor(incoming, bubbled), font: .normal(presentation.fontSize))
        }
        let context = interaction.interactionContext
        let chat = presentation.chat
        let caption = ChatMessageEntities.applyMessageEntities(with: [TextEntitiesMessageAttribute(entities: entities)], for: text, message: message, context: context,
                                                               fontSize: presentation.fontSize, openInfo: interaction.openInfo, botCommand: interaction.sendPlainText,
                                                               hashtag: interaction.hashtag, applyProxy: interaction.applyProxy,
                                                               textColor: chat.textColor(incoming, bubbled), linkColor: chat.linkColor(incoming, bubbled),
                                                               monospacedPre: chat.monospacedPreColor(incoming, bubbled), monospacedCode: chat.monospacedCodeColor(incoming, bubbled),
                                                               mediaDuration: mediaDuration, timecode: timecode, openBank: interaction.openBank,
                                                               blockColor: chat.blockColor(context.peerNameColors, message: message, isIncoming: incoming, bubbled: bubbled),
                                                               isDark: presentation.colors.isDark, bubbled: bubbled,
                                                               openPhoneNumber: interaction.openPhoneNumberContextMenu, openTonAddress: interaction.openTonAddressContextMenu,
                                                               ignoreLinks: !entry.additionalData.canHighlightLinks && incoming).mutableCopy() as! NSMutableAttributedString
        if LockdownContentPolicy.restricts(message) {
            caption.removeAttribute(TextInputAttributes.customEmoji, range: caption.range)
        } else {
            InlineStickerItem.apply(to: caption, associatedMedia: message.associatedMedia)
        }
        caption.removeWhitespaceFromQuoteAttribute()
        return caption
    }

    static func decorations(_ caption: NSAttributedString?, presentation: TelegramPresentationTheme, incoming: Bool, bubbled: Bool,
                            interactions: TextViewInteractions, searchQuery: String? = nil) -> ChatCompactTextLayout.Decorations? {
        guard let caption else { return nil }
        let highlight = searchQuery.flatMap { rangeOfSearch($0, in: caption.string) }
            .map { (range: $0, color: presentation.colors.accentIcon.withAlphaComponent(0.5).cgColor) }
        guard highlight != nil || !ChatCompactTextItem.plain(caption) else { return nil }
        return .init(strokeLinks: presentation.chat.strokeLinks(incoming, bubbled), isDomainLink: interactions.isDomainLink,
                     vouchedKeys: ChatLoomTextBubble.AttributeKeys.vouched([.links, .entities]), highlight: highlight)
    }
}
