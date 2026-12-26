import Foundation
import ChatCore
import ChatHistoryModel
import InputTextView
import LoomUI
import ChatModeTypes
import Postbox
import TelegramCore
import TelegramMedia
import TelegramTheme
import TelegramUtils
import Colors; import FoundationUtils
import InputView
import ReactionsLayout

public enum ChatCompactCaption {
    public final class Text {
        public let spans: ChatTextSpans

        public init(spans: ChatTextSpans) {
            self.spans = spans
        }

        public var string: String { spans.string }

        var isPlain: Bool { !spans.hasStyles && spans.links.isEmpty }
    }

    public final class State {
        public let message: Message
        public let index: Int
        public let text: Text
        public let decorations: ChatCompactTextLayout.Decorations?
        public let rich: Rich?
        public let interactions: TextViewInteractions
        public private(set) var layout: Layout?
        public private(set) var host: ChatHostSelectableText?

        public var menuText: ChatDrawnSelectableText? { host as ChatDrawnSelectableText? ?? layout?.menuText }
        public var quoteLayout: ChatLoomQuoteLayout? { layout?.quoteLayout(selectable: host) }

        public init(message: Message, index: Int = 0, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme,
                    incoming: Bool, bubbled: Bool, video: TelegramMediaFile? = nil, timecode: @escaping (Double?) -> Void = { _ in }) {
            self.message = message
            self.index = index
            let interactions: TextViewInteractions = LinkHooks.globalLinkExecutor()
            let text = ChatCompactCaption.text(message, entry: entry, interaction: interaction, presentation: presentation,
                                               incoming: incoming, bubbled: bubbled, video: video, timecode: timecode)
            self.interactions = interactions
            self.text = text
            self.decorations = ChatCompactCaption.decorations(text, presentation: presentation, incoming: incoming, bubbled: bubbled,
                                                              interactions: interactions, searchQuery: entry.additionalData.highlightFoundText?.query)
            self.rich = ChatCompactCaption.Rich.make(text, message: message, entry: entry, interaction: interaction, presentation: presentation,
                                                     incoming: incoming, bubbled: bubbled, interactions: interactions)
        }

        public func layout(width: CGFloat, fallbackPlain: Bool = false) -> Layout? {
            ChatCompactCaption.layout(text, width: width, decorations: decorations, rich: rich, fallbackPlain: fallbackPlain)
        }

        public func apply(_ next: Layout?, presentation: TelegramPresentationTheme, incoming: Bool, bubbled: Bool, cachedData: CachedPeerData?) {
            next?.preserveFoldedSelection(from: layout)
            layout = next
            let mayItems = !message.containsSecretMedia && !message.isCopyProtected(cachedData: cachedData)
            host = next?.selectable(interactions: interactions, mayItems: mayItems,
                                    selectText: presentation.chat.bubble(incoming, bubbled).selectText, replacing: host)
        }
    }

    public static func richEntity(_ type: MessageTextEntityType) -> Bool {
        switch type {
        case .CustomEmoji, .Spoiler, .Code, .Pre, .BlockQuote:
            return true
        default:
            return false
        }
    }

    public struct Rich {
        public let selectText: PlatformColor
        public let strokeLinks: Bool
        public let mayItems: Bool
        public let spoilerColor: PlatformColor
        public let spoilerRevealed: Bool
        let rules: CompactCaptionRules
        public var hasExpandableQuote: Bool { rules.hasExpandableQuote }
        public let revealedQuotes: Set<Int>
        public let messageId: MessageId
        public let interactions: TextViewInteractions

        public static func make(_ caption: Any?, message: Message, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme,
                         incoming: Bool, bubbled: Bool, interactions: TextViewInteractions, expandableQuotesOnly: Bool = false) -> Rich? {
            guard caption != nil else { return nil }
            let entities = ChatCompactTextEntry.replacementText(message, entry: entry)?.entities ?? message.textEntitiesAttribute?.entities ?? []
            let kinds = entities.map { entity -> CompactCaptionRules.Entity in
                entity.type == .BlockQuote(isCollapsed: true) ? .expandableQuote : richEntity(entity.type) ? .rich : .plain
            }
            guard let rules = CompactCaptionRules(kinds, expandableQuotesOnly: expandableQuotesOnly) else { return nil }
            let chat = presentation.chat
            return Rich(selectText: chat.bubble(incoming, bubbled).selectText, strokeLinks: chat.bubble(incoming, bubbled).strokeLinks,
                        mayItems: !message.containsSecretMedia && !message.isCopyProtected(cachedData: interaction.presentation.cachedData),
                        spoilerColor: bubbled ? chat.bubble(incoming, true).grayText : chat.bubble(incoming, false).text,
                        spoilerRevealed: interaction.presentation.interfaceState.revealedSpoilers.contains(message.id),
                        rules: rules,
                        revealedQuotes: entry.additionalData.quoteRevealed, messageId: message.id,
                        interactions: interactions)
        }

        public func body(_ text: Text, width: CGFloat) -> Layout? {
            switch rules.body(hasBlocks: text.spans.hasBlocks) {
            case .folded:
                let spoilerColor = spoilerRevealed ? nil : spoilerColor
                let layout = ChatLoomFoldedText(spans: text.spans, revealed: revealedQuotes, interactions: interactions, strokeLinks: strokeLinks,
                                                spoilerColor: spoilerColor, mayItems: mayItems, selectText: selectText, width: width)
                guard !layout.blocks.isEmpty else { return nil }
                let lastLine = layout.lastLine.flatMap { line in
                    CompactCaptionRules.lastLine(width: line.frame.width, endsInBlock: layout.lastLineIsBlock, blockWidth: layout.size.width,
                                                 timeFollows: ChatCompactRowGeometry.timeFollows(lineIsRTL: line.isRightToLeft))
                }
                let blocks = layout.blocks.map { (text: $0.text as ChatDrawnSelectableText, fold: $0.fold, y: $0.y) }
                return .folded(.init(size: layout.size, lastLine: lastLine, blocks: blocks, blockRanges: layout.blockRanges,
                                     messageId: messageId, value: text.spans, interactions: interactions, mayItems: mayItems, selectText: selectText,
                                     families: layout.families))
            case .spans:
                guard let rich = ChatCompactRichBody(text.spans, width: width, selectText: selectText, strokeLinks: strokeLinks, mayItems: mayItems,
                                                     spoilerColor: spoilerColor, spoilerRevealed: spoilerRevealed, interactions: interactions) else { return nil }
                return .rich(rich, messageId: messageId)
            case .paragraph:
                guard let rich = ChatCompactRichBody(paragraph: text.spans.paragraph, width: width, selectText: selectText, strokeLinks: strokeLinks, mayItems: mayItems,
                                                     spoilerColor: spoilerColor, spoilerRevealed: spoilerRevealed, interactions: interactions) else { return nil }
                return .rich(rich, messageId: messageId)
            }
        }
    }

    public struct Folded {
        public let size: CGSize
        public let lastLine: (width: CGFloat, single: Bool)?
        public let blocks: [(text: ChatDrawnSelectableText, fold: ChatLoomDrawnTextFold, y: CGFloat)]
        let blockRanges: [NSRange]
        public let messageId: MessageId
        let value: ChatTextValue
        let interactions: TextViewInteractions
        let mayItems: Bool
        let selectText: PlatformColor
        public let families: ChatLoomBubbleFamilies

        var menuText: ChatHostSelectableText? {
            guard let menu = ChatHostSelectableText.menuText(value, interactions: interactions, mayItems: mayItems, selectText: selectText) else { return nil }
            if let block = blocks.first(where: { $0.text.hasSelectText && $0.text.selectedRange.range.length > 0 }), blockRanges.indices.contains(block.fold.index),
               let selection = block.text.selectedRange.range.intersection(NSRange(location: 0, length: blockRanges[block.fold.index].length)) {
                var selected = block.text.selectedRange
                selected.range = NSRange(location: blockRanges[block.fold.index].location + selection.location, length: selection.length)
                menu.selectedRange = selected
            }
            return menu
        }
    }

    public enum Layout {
        case host(LoomHostTextLayout, spans: ChatTextSpans)
        case rich(ChatCompactRichBody, messageId: MessageId)
        case folded(Folded)

        public var host: LoomHostTextLayout? {
            switch self {
            case let .host(host, _): return host
            case let .rich(rich, _): return rich.host
            case .folded: return nil
            }
        }

        public var size: CGSize {
            switch self {
            case let .host(host, _): return host.size
            case let .rich(rich, _): return rich.host.size
            case let .folded(layout): return layout.size
            }
        }

        public var lastLine: (width: CGFloat, single: Bool)? {
            switch self {
            case let .host(host, _): return ChatCompactRowGeometry.lastLine(host)
            case let .rich(rich, _): return ChatCompactRowGeometry.lastLine(rich.host)
            case let .folded(layout): return layout.lastLine
            }
        }

        public var families: ChatLoomBubbleFamilies {
            switch self {
            case .host: return []
            case .rich: return .richText
            case let .folded(layout): return layout.families
            }
        }

        public var menuText: ChatDrawnSelectableText? {
            guard case let .folded(layout) = self else { return nil }
            return layout.menuText
        }

        public func quoteLayout(selectable: ChatHostSelectableText?) -> ChatLoomQuoteLayout? {
            if let selectable { return .init(selectable) }
            guard case let .folded(layout) = self else { return nil }
            return .init(value: layout.value, blockRanges: layout.blockRanges, blocks: layout.blocks.map { ($0.text, $0.fold) })
        }

        public func selectable(interactions: TextViewInteractions, mayItems: Bool, selectText: PlatformColor,
                               replacing previous: ChatHostSelectableText? = nil) -> ChatHostSelectableText? {
            let selectable: ChatHostSelectableText
            switch self {
            case let .host(host, spans):
                selectable = ChatHostSelectableText(host: host, value: spans, interactions: interactions, mayItems: mayItems,
                                                     alwaysStaticItems: true, selectText: selectText)
            case let .rich(rich, _):
                selectable = rich.selectable
            case .folded:
                return nil
            }
            if let previous, previous.value.string == selectable.value.string {
                selectable.selectedRange = previous.selectedRange
            }
            return selectable
        }

        public func preserveFoldedSelection(from previous: Layout?) {
            guard case let .folded(layout) = self, case let .folded(previous)? = previous,
                  layout.value.string == previous.value.string else { return }
            for block in layout.blocks {
                guard let old = previous.blocks.first(where: { $0.fold.index == block.fold.index }),
                      block.text.value.string == old.text.value.string else { continue }
                block.text.selectedRange = old.text.selectedRange
            }
        }

        public func parts(origin: CGPoint, prefix: String = "t") -> [ChatLoomTextBubble.Part] {
            guard case let .folded(layout) = self else { return [] }
            return layout.blocks.map { block in
                .init(suffix: "\(prefix)\(block.fold.index)",
                      text: .init(block.text, drawingSize: block.text.layoutSize, origin: origin.offsetBy(dx: 0, dy: block.y), fold: block.fold))
            }
        }

        public func runs(origin: CGPoint, prefix: String = "t", unfoldedPart: String = "t") -> [ChatLoomDrawnTextRun] {
            switch self {
            case .host:
                return []
            case let .rich(rich, messageId):
                return rich.runs(origin: origin, part: unfoldedPart, messageId: messageId)
            case let .folded(layout):
                return layout.blocks.flatMap { block in
                    ChatLoomDrawnHostText.runs(part: "\(prefix)\(block.fold.index)", layout: block.text, origin: origin.offsetBy(dx: 0, dy: block.y),
                                               fold: block.fold, messageId: layout.messageId)
                }
            }
        }
    }

    public static func layout(_ text: Text, width: CGFloat, decorations: ChatCompactTextLayout.Decorations?, rich: Rich?,
                              fallbackPlain: Bool = false) -> Layout? {
        guard let rich else { return plain(text.spans, width: width, decorations: decorations) }
        return rich.rules.layout(rich.body(text, width: width), fallbackPlain: fallbackPlain) {
            plain(text.spans, width: width, decorations: decorations)
        }
    }

    private static func plain(_ spans: ChatTextSpans, width: CGFloat, decorations: ChatCompactTextLayout.Decorations?) -> Layout? {
        guard let layout = spans.layout(width: width) else { return nil }
        let strokes = decorations.flatMap { decorations in decorations.strokeLinks ? { decorations.isDomainLink($0, $1) } : nil }
        return .host(spans.decorated(layout.host, strokesLink: strokes, highlight: decorations?.highlight), spans: spans)
    }

    public static func text(_ message: Message, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme,
                            incoming: Bool, bubbled: Bool, video: TelegramMediaFile? = nil, timecode: @escaping (Double?) -> Void = { _ in }) -> Text {
        let replacement = ChatCompactTextEntry.replacementText(message, entry: entry)
        let text = replacement?.text ?? message.text
        let entities = replacement?.entities ?? message.textEntitiesAttribute?.entities ?? []
        let mediaDuration = video.flatMap { $0.isVideo && !$0.isAnimated ? $0.duration : nil }
        let context = interaction.interactionContext
        let chat = presentation.chat
        if entities.isEmpty, mediaDuration == nil {
            return Text(spans: ChatTextSpans(text, color: chat.bubble(incoming, bubbled).text, font: .normal(presentation.fontSize)))
        }
        return Text(spans: ChatMessageEntities.bodySpans(text, entities: entities, message: message, context: context, fontSize: presentation.fontSize,
                                                                 openInfo: interaction.openInfo, botCommand: interaction.sendPlainText, hashtag: interaction.hashtag,
                                                                 applyProxy: interaction.applyProxy, openBank: interaction.openBank,
                                                                 textColor: chat.bubble(incoming, bubbled).text, linkColor: chat.bubble(incoming, bubbled).link,
                                                                 monospacedCode: chat.bubble(incoming, bubbled).monospacedCode,
                                                                 openPhoneNumber: interaction.openPhoneNumberContextMenu, openTonAddress: interaction.openTonAddressContextMenu,
                                                                 ignoreLinks: !entry.additionalData.canHighlightLinks && incoming, spoilers: true,
                                                                 emoji: LockdownContentPolicy.restricts(message) ? .dropped : .embedded(message.associatedMedia),
                                                                 blocks: ChatCompactTextEntry.blocks(message, entry: entry, interaction: interaction, presentation: presentation,
                                                                                incoming: incoming, bubbled: bubbled, syntax: false),
                                                                 mediaDuration: mediaDuration, timecode: timecode)
            ?? ChatTextSpans(text, color: chat.bubble(incoming, bubbled).text, font: .normal(presentation.fontSize)))
    }

    public static func decorations(_ caption: Text?, presentation: TelegramPresentationTheme, incoming: Bool, bubbled: Bool,
                            interactions: TextViewInteractions, searchQuery: String? = nil) -> ChatCompactTextLayout.Decorations? {
        guard let caption else { return nil }
        let highlight = searchQuery.flatMap { caption.string.range(of: $0, options: .caseInsensitive) }
            .map { (range: NSRange($0, in: caption.string), color: presentation.colors.accentIcon.withAlphaComponent(0.5).cgColor) }
        guard highlight != nil || !caption.isPlain else { return nil }
        return .init(strokeLinks: presentation.chat.bubble(incoming, bubbled).strokeLinks, isDomainLink: interactions.isDomainLink,
                     highlight: highlight)
    }
}
