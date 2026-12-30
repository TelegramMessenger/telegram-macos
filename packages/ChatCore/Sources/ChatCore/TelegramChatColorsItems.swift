import LoomCore; import Foundation
import Colors
import ChatHistoryModel
import TelegramCore
import ColorPalette
import TelegramContext
import TelegramTheme
import TelegramUtils

extension TelegramChatColors {
    private func replyAuthor(_ message: EngineRawMessage?) -> EngineRawPeer? {
        guard let message, let replyAttribute = message.replyAttribute else { return nil }
        return message.associatedMessages[replyAttribute.messageId]?.effectiveAuthor
    }

    private func line(_ own: PeerNameColors.Colors?, shown: Bool, _ color: PlatformColor, side: PlatformColor) -> PeerNameColors.Colors {
        if let own, shown { return own }
        return .init(main: color, secondary: own?.secondary == nil ? nil : side, tertiary: own?.tertiary == nil ? nil : side)
    }

    public func replyTitle(message: EngineRawMessage?, incoming: Bool, bubbled: Bool, hasBubble: Bool, context: any AccountContextProtocol, presentation app: TelegramPresentationTheme) -> PeerNameColors.Colors {
        let color = hasBubble ? (incoming ? app.colors.chatReplyTitleBubble_incoming : app.colors.chatReplyTitleBubble_outgoing) : app.colors.chatReplyTitle
        return line(replyAuthor(message)?.nameColor?.nameColors(context), shown: (incoming || !bubbled) && !app.colors.parent.isMonochrome, color, side: color)
    }
    
    public func blockColor(_ colors: PeerNameColors, message: EngineRawMessage, isIncoming: Bool, bubbled: Bool) -> PeerNameColors.Colors {
        let author = message.forwardInfo != nil ? message.forwardInfo?.author : message.effectiveAuthor
        let color = bubbled ? (isIncoming ? self.palette.chatReplyTitleBubble_incoming : self.palette.chatReplyTitleBubble_outgoing) : self.palette.chatReplyTitle
        return line(author?.nameColor?.nameColors(colors), shown: (isIncoming || !bubbled) && !palette.parent.isMonochrome, color, side: color.withAlphaComponent(0.2))
    }
    
    public func replyPattern(_ message: EngineRawMessage?) -> Int64? {
        return replyAuthor(message).flatMap { backgroundEmojiId(of: $0, nameColor: $0.nameColor) }
    }
    
    public func replyGiftEmojiId(_ message: EngineRawMessage?) -> Int64? {
        if case let .collectible(value)? = replyAuthor(message)?.nameColor {
            return value.giftEmojiFileId
        }
        return nil
    }
    
    public func webPreviewPattern(_ message: EngineRawMessage?) -> Int64? {
        if let message = message, let author = message.author, let nameColor = author.nameColor {
            return backgroundEmojiId(of: author, nameColor: nameColor)
        }
        return nil
    }

    private func backgroundEmojiId(of author: EngineRawPeer, nameColor: PeerColor?) -> Int64? {
        if case let .collectible(value)? = nameColor {
            return value.backgroundEmojiId
        }
        return author.backgroundEmojiId
    }
    
    private static let quoteBaseImage = themeImage(.iconQuote)

    private func replyQuote(_ message: EngineRawMessage?, context: any AccountContextProtocol, app: TelegramPresentationTheme, incoming: Bool, bubbled: Bool, hasBubble: Bool) -> LoomPixelImage {
        if !app.colors.parent.isMonochrome, incoming || !bubbled, let nameColor = replyAuthor(message).flatMap({ EnginePeer($0).namePeerColor }) {
            let color = context.peerNameColors.get(nameColor).main
            return Self.quoteBaseImage.precomposed(color.cgColor)
        }
        return app.icons[!hasBubble ? .message_quote_accent : incoming ? .message_quote_bubble_incoming : .message_quote_bubble_outgoing]
    }
    
    func historyReplyPresentation(message: EngineRawMessage, context: any AccountContextProtocol, app: TelegramPresentationTheme,
                                  incoming: Bool, bubbled: Bool, hasBubble: Bool, background: PlatformColor? = nil) -> ChatAccessoryPresentation {
        let colors = replyTitle(message: message, incoming: incoming, bubbled: bubbled, hasBubble: hasBubble, context: context, presentation: app)
        let background = background ?? (hasBubble ? bubble(incoming, bubbled).background : bubbled ? app.colors.grayForeground : app.colors.background)
        let text = hasBubble ? (incoming ? app.colors.chatReplyTextEnabledBubble_incoming : app.colors.chatReplyTextEnabledBubble_outgoing) : app.colors.chatReplyTextEnabled
        return ChatAccessoryPresentation(background: background, colors: colors, enabledText: text, disabledText: colors.main,
                                         quoteIcon: replyQuote(message, context: context, app: app, incoming: incoming, bubbled: bubbled, hasBubble: hasBubble),
                                         pattern: replyPattern(message), giftEmojiFileId: replyGiftEmojiId(message), app: app)
    }
}
