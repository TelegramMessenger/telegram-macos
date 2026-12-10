import Cocoa
import ChatHistoryModel
import InlineStickerLayer
import InputTextView
import LoomUI
import MessageUtils
import Postbox
import TelegramContext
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
        let hasExpandableQuote: Bool
        let revealedQuotes: Set<Int>
        let messageId: MessageId
        let context: any AccountContextProtocol
        let interactions: TextViewInteractions

        static func make(_ caption: NSAttributedString?, message: Message, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme,
                         incoming: Bool, bubbled: Bool, interactions: TextViewInteractions, expandableQuotesOnly: Bool = false) -> Rich? {
            guard caption != nil else { return nil }
            let entities = ChatCompactTextEntry.replacementText(message, entry: entry)?.entities ?? message.textEntitiesAttribute?.entities ?? []
            let hasExpandableQuote = entities.contains { $0.type == .BlockQuote(isCollapsed: true) }
            guard hasExpandableQuote || (!expandableQuotesOnly && entities.contains(where: { richEntity($0.type) })) else { return nil }
            let chat = presentation.chat
            return Rich(selectText: chat.selectText(incoming, bubbled), strokeLinks: chat.strokeLinks(incoming, bubbled),
                        mayItems: !message.isCopyProtected(cachedData: interaction.presentation.cachedData),
                        spoilerColor: bubbled ? chat.grayText(incoming, true) : chat.textColor(incoming, false),
                        spoilerRevealed: interaction.presentation.interfaceState.revealedSpoilers.contains(message.id),
                        hasExpandableQuote: hasExpandableQuote,
                        revealedQuotes: entry.additionalData.quoteRevealed, messageId: message.id,
                        context: interaction.interactionContext, interactions: interactions)
        }

        func body(_ caption: NSAttributedString, width: CGFloat) -> Layout? {
            if hasExpandableQuote {
                let layout = FoldingTextLayout.make(caption, context: context, revealed: revealedQuotes, takeLayout: {
                    TextViewLayout($0, selectText: selectText, strokeLinks: strokeLinks, alwaysStaticItems: true,
                                   disableTooltips: false, mayItems: mayItems, spoilerColor: spoilerColor, isSpoilerRevealed: spoilerRevealed)
                })
                layout.set(interactions)
                layout.measure(width: width)
                guard let blocks = ChatLoomDrawnHostText.bodyBlocks(layout), !blocks.isEmpty,
                      let families = ChatLoomDrawnHostText.bodyFamilies(blocks, ChatLoomTextBubble.textFamilies) else { return nil }
                let size = layout.size
                let lastLine = layout.lastLineIsRtl ? nil : layout.lastLine.map {
                    (width: layout.lastLineIsBlock ? size.width : $0.frame.width, single: false)
                }
                return .folded(.init(size: size, lastLine: lastLine, blocks: blocks, messageId: messageId,
                                     menuText: TextViewLayout(caption, mayItems: mayItems), families: families))
            }
            guard let rich = ChatCompactRichBody(caption, width: width, selectText: selectText, strokeLinks: strokeLinks, mayItems: mayItems,
                                                 spoilerColor: spoilerColor, spoilerRevealed: spoilerRevealed) else { return nil }
            return .host(rich.host, rich: rich)
        }
    }

    struct Folded {
        let size: CGSize
        let lastLine: (width: CGFloat, single: Bool)?
        let blocks: [(text: TextViewLayout, fold: ChatLoomDrawnTextFold, y: CGFloat)]
        let messageId: MessageId
        let menuText: TextViewLayout
        let families: ChatLoomBubbleFamilies
    }

    enum Layout {
        case host(LoomHostTextLayout, rich: ChatCompactRichBody? = nil)
        case folded(Folded)

        var host: LoomHostTextLayout? {
            if case let .host(host, _) = self { return host }
            return nil
        }

        var size: CGSize {
            switch self {
            case let .host(host, _): return host.size
            case let .folded(layout): return layout.size
            }
        }

        var lastLine: (width: CGFloat, single: Bool)? {
            switch self {
            case let .host(host, _): return ChatCompactRowGeometry.lastLine(host)
            case let .folded(layout): return layout.lastLine
            }
        }

        var families: ChatLoomBubbleFamilies {
            switch self {
            case let .host(_, rich): return rich == nil ? [] : .richText
            case let .folded(layout): return layout.families
            }
        }

        var menuText: TextViewLayout? {
            guard case let .folded(layout) = self else { return nil }
            return layout.blocks.first(where: { $0.text.selectedRange.hasSelectText })?.text ?? layout.menuText
        }

        func parts(origin: CGPoint, prefix: String = "t") -> [ChatLoomTextBubble.Part] {
            guard case let .folded(layout) = self else { return [] }
            return layout.blocks.map { block in
                .init(suffix: "\(prefix)\(block.fold.index)",
                      text: .init(block.text, drawingSize: block.text.layoutSize, origin: origin.offsetBy(dx: 0, dy: block.y), fold: block.fold))
            }
        }

        func runs(origin: CGPoint, prefix: String = "t") -> [ChatLoomDrawnTextRun] {
            switch self {
            case let .host(_, rich): return rich?.runs(origin: origin) ?? []
            case let .folded(layout):
                return layout.blocks.flatMap { block in
                    ChatLoomDrawnHostText.runs(part: "\(prefix)\(block.fold.index)", layout: block.text, origin: origin.offsetBy(dx: 0, dy: block.y),
                                               fold: block.fold, messageId: layout.messageId)
                }
            }
        }
    }

    static func layout(_ caption: NSAttributedString, width: CGFloat, decorations: ChatCompactTextLayout.Decorations?, rich: Rich?, fallbackPlain: Bool = false) -> Layout? {
        if let rich {
            let layout = rich.body(caption, width: width)
            if layout != nil || rich.hasExpandableQuote || !fallbackPlain { return layout }
        }
        return ChatCompactTextLayout.body(caption, maxWidth: width, decorations: decorations).map { .host($0) }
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
