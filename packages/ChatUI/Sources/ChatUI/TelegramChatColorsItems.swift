import Cocoa
import ChatHistoryModel
import TGUIKit
import TelegramCore
import ColorPalette
import Postbox
import TelegramContext
import TelegramTheme
import TelegramUtils

extension TelegramChatColors {
    public func instantPageIcon(_ incoming: Bool, _ bubbled: Bool, presentation: TelegramPresentationTheme) -> CGImage {
        return bubbled ? incoming ? presentation.icons.chatInstantViewBubble_incoming : presentation.icons.chatInstantViewBubble_outgoing : presentation.icons.chatInstantView
    }
    
    public func peerName(_ index: Int) -> NSColor {
        let array = [theme.colors.groupPeerNameRed,
                     theme.colors.groupPeerNameOrange,
                     theme.colors.groupPeerNameViolet,
                     theme.colors.groupPeerNameGreen,
                     theme.colors.groupPeerNameCyan,
                     theme.colors.groupPeerNameLightBlue,
                     theme.colors.groupPeerNameBlue]
        
        return array[index]
    }
    
    func replyTitle(message: Message?, incoming: Bool, bubbled: Bool, hasBubble: Bool, context: any AccountContextProtocol, presentation: TelegramPresentationTheme) -> PeerNameColors.Colors {
        replyTitle(message, context: context, app: presentation, incoming: incoming, bubbled: bubbled, hasBubble: hasBubble)
    }

    private func replyTitle(_ message: Message?, context: any AccountContextProtocol, app: TelegramPresentationTheme, incoming: Bool, bubbled: Bool, hasBubble: Bool) -> PeerNameColors.Colors {
        
        var hasSecondary: Bool = false
        var hasTertiary: Bool = false
        
        if let message, let replyAttr = message.replyAttribute, let replyMessage = message.associatedMessages[replyAttr.messageId], let author = replyMessage.effectiveAuthor {
            let accept = incoming || !bubbled
            if let nameColor = author.nameColor {
                let color = nameColor.nameColors(context)
                if accept && !app.colors.parent.isMonochrome {
                    return color
                }
                hasSecondary = color.secondary != nil
                hasTertiary = color.tertiary != nil
            }
        }
        let color = hasBubble ? (incoming ? app.colors.chatReplyTitleBubble_incoming : app.colors.chatReplyTitleBubble_outgoing) : app.colors.chatReplyTitle
        
        let secondary = hasSecondary ? color : nil
        let tertiary = hasTertiary ? color : nil

        return .init(main: color, secondary: secondary, tertiary: tertiary)

    }
    
    public func blockColor(_ colors: PeerNameColors, message: Message, isIncoming: Bool, bubbled: Bool) -> PeerNameColors.Colors {
        var hasSecondary: Bool = false
        var hasTertiary: Bool = false
        var author: Peer?
        if let forwardInfo = message.forwardInfo {
            author = forwardInfo.author
        } else {
            author = message.effectiveAuthor
        }
        if let author = author {
            if let nameColor = author.nameColor {
                let color =  nameColor.nameColors(colors)
                if (isIncoming || !bubbled) && !palette.parent.isMonochrome {
                    return color
                }
                hasSecondary = color.secondary != nil
                hasTertiary = color.tertiary != nil
            }
        }
        let color = bubbled ? (isIncoming ? self.palette.chatReplyTitleBubble_incoming : self.palette.chatReplyTitleBubble_outgoing) : self.palette.chatReplyTitle
        
        let secondary = hasSecondary ? color.withAlphaComponent(0.2) : nil
        let tertiary = hasTertiary ? color.withAlphaComponent(0.2) : nil

        return .init(main: color, secondary: secondary, tertiary: tertiary)
    }
    
    
    public func replyPattern(_ message: Message?) -> Int64? {
        if let message = message, let replyAttr = message.replyAttribute, let replyMessage = message.associatedMessages[replyAttr.messageId], let author = replyMessage.effectiveAuthor {
            if let name = author.nameColor {
                switch name {
                case let .collectible(value):
                    return value.backgroundEmojiId
                default:
                    return author.backgroundEmojiId
                }
            }
            return author.backgroundEmojiId
        }
        return nil
    }
    
    public func replyGiftEmojiId(_ message: Message?) -> Int64? {
        if let message = message, let replyAttr = message.replyAttribute, let replyMessage = message.associatedMessages[replyAttr.messageId], let author = replyMessage.effectiveAuthor {
            if let name = author.nameColor {
                switch name {
                case let .collectible(value):
                    return value.giftEmojiFileId
                default:
                    break
                }
            }
        }
        return nil
    }
    
    public func webPreviewPattern(_ message: Message?) -> Int64? {
        if let message = message, let author = message.author {
            if let name = author.nameColor {
                switch name {
                case let .collectible(value):
                    return value.backgroundEmojiId
                default:
                    return author.backgroundEmojiId
                }
            }
        }
        return nil
    }
    
    private static let quoteBaseImage: NSImage = TelegramThemeHooks.shared.image(.iconQuote)

    private func replyQuote(_ message: Message?, context: any AccountContextProtocol, app: TelegramPresentationTheme, incoming: Bool, bubbled: Bool, hasBubble: Bool) -> CGImage {
        if !app.colors.parent.isMonochrome, let message, let replyAttr = message.replyAttribute, let replyMessage = message.associatedMessages[replyAttr.messageId], let author = replyMessage.effectiveAuthor {
            if incoming || !bubbled {
                if let nameColor = author.namePeerColor {
                    let color = context.peerNameColors.get(nameColor).main
                    return app.resourceCache.image(Int32(bitPattern: color.rgb), {
                        Self.quoteBaseImage.precomposed(color)
                    })
                }
            }
        }
        return hasBubble ? (incoming ? app.icons.message_quote_bubble_incoming : app.icons.message_quote_bubble_outgoing) : app.icons.message_quote_accent
    }
    
    func historyReplyPresentation(message: Message, context: any AccountContextProtocol, app: TelegramPresentationTheme,
                                  incoming: Bool, bubbled: Bool, hasBubble: Bool, background: NSColor? = nil) -> ChatAccessoryPresentation {
        let colors = replyTitle(message, context: context, app: app, incoming: incoming, bubbled: bubbled, hasBubble: hasBubble)
        let background = background ?? (hasBubble ? backgroundColor(incoming, bubbled) : bubbled ? app.colors.grayForeground : app.colors.background)
        let text = hasBubble ? (incoming ? app.colors.chatReplyTextEnabledBubble_incoming : app.colors.chatReplyTextEnabledBubble_outgoing) : app.colors.chatReplyTextEnabled
        return ChatAccessoryPresentation(background: background, colors: colors, enabledText: text, disabledText: colors.main,
                                         quoteIcon: replyQuote(message, context: context, app: app, incoming: incoming, bubbled: bubbled, hasBubble: hasBubble),
                                         pattern: replyPattern(message), giftEmojiFileId: replyGiftEmojiId(message), app: app)
    }
}
