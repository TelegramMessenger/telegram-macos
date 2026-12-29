import LoomCore; import LoomUI; import Foundation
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

    public func replyTitle(message: EngineRawMessage?, incoming: Bool, bubbled: Bool, hasBubble: Bool, context: any AccountContextProtocol, presentation app: TelegramPresentationTheme) -> PeerNameColors.Colors {
        var hasSecondary: Bool = false
        var hasTertiary: Bool = false
        
        if let nameColor = replyAuthor(message)?.nameColor {
            let color = nameColor.nameColors(context)
            if (incoming || !bubbled) && !app.colors.parent.isMonochrome {
                return color
            }
            hasSecondary = color.secondary != nil
            hasTertiary = color.tertiary != nil
        }
        let color = hasBubble ? (incoming ? app.colors.chatReplyTitleBubble_incoming : app.colors.chatReplyTitleBubble_outgoing) : app.colors.chatReplyTitle
        
        let secondary = hasSecondary ? color : nil
        let tertiary = hasTertiary ? color : nil

        return .init(main: color, secondary: secondary, tertiary: tertiary)

    }
    
    public func blockColor(_ colors: PeerNameColors, message: EngineRawMessage, isIncoming: Bool, bubbled: Bool) -> PeerNameColors.Colors {
        var hasSecondary: Bool = false
        var hasTertiary: Bool = false
        let author = message.forwardInfo != nil ? message.forwardInfo?.author : message.effectiveAuthor
        if let nameColor = author?.nameColor {
            let color = nameColor.nameColors(colors)
            if (isIncoming || !bubbled) && !palette.parent.isMonochrome {
                return color
            }
            hasSecondary = color.secondary != nil
            hasTertiary = color.tertiary != nil
        }
        let color = bubbled ? (isIncoming ? self.palette.chatReplyTitleBubble_incoming : self.palette.chatReplyTitleBubble_outgoing) : self.palette.chatReplyTitle
        
        let secondary = hasSecondary ? color.withAlphaComponent(0.2) : nil
        let tertiary = hasTertiary ? color.withAlphaComponent(0.2) : nil

        return .init(main: color, secondary: secondary, tertiary: tertiary)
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
