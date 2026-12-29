import LoomCore
import Foundation
import ChatCore
import ColorPalette
import LoomUI
import TelegramCore
import TelegramTheme
import PlatformServices; import FoundationUtils
import ChatModeTypes

struct ChatCompactAdCard {
    struct Source {
        let ad: AdMessageAttribute
        let text: ChatTextSpans
        let activity: PeerNameColors.Colors
        let actionText: ChatTextSpans
        var action: ChatHostSelectableText
        let whatThis: ChatHostSelectableText?
        let families: ChatLoomBubbleFamilies
    }

    static let insets = PlatformEdgeInsets(top: 3, left: 8.0, bottom: 5, right: 6)
    static let imageTop: CGFloat = 3
    static let buttonHeight: CGFloat = 39
    static let maxLines = 10

    let source: Source
    let maxWidth: CGFloat
    let text: ChatHostSelectableText
    let firstLineWidth: CGFloat

    var contentRect: CGRect {
        CGRect(x: Self.insets.left, y: Self.insets.top, width: maxWidth, height: text.layoutSize.height + Self.buttonHeight)
    }

    var webpageSize: CGSize {
        CGSize(width: maxWidth + Self.insets.left + Self.insets.right, height: contentRect.height + Self.insets.top + Self.insets.bottom)
    }

    var contentSize: CGSize {
        CGSize(width: webpageSize.width, height: webpageSize.height + ChatHistoryMetrics.defaultContentInnerInset)
    }

    static func handles(_ message: EngineMessage) -> Bool {
        guard let ad = message._asMessage().adAttribute, !ad.hasContentMedia, message.media.isEmpty, message.forwardInfo == nil,
              message.author != nil, !message.text.isEmpty, message.text == message.text.trimmed else { return false }
        for attribute in message.attributes {
            switch attribute {
            case is AdMessageAttribute:
                break
            case let attribute as TextEntitiesMessageAttribute:
                for entity in attribute.entities {
                    switch entity.type {
                    case .Bold, .Italic:
                        break
                    default:
                        return false
                    }
                }
            default:
                return false
            }
        }
        return true
    }

    static func source(_ message: EngineMessage, interaction: ChatInteraction, presentation: TelegramPresentationTheme, isBubbled: Bool) -> Source? {
        let plain = message._asMessage()
        guard handles(message), let ad = plain.adAttribute, let buttonText = ad.previewButtonText, let author = plain.author else { return nil }
        let context = interaction.interactionContext
        guard presentation.chat.webPreviewPattern(plain) == nil else { return nil }
        let activity = presentation.chat.webPreviewActivity(context.peerNameColors, message: plain, account: context.account, bubbled: isBubbled)
        let textColor = presentation.chat.bubble(true, isBubbled).text
        let linkColor = presentation.chat.bubble(true, isBubbled).link
        let fontSize = presentation.fontSize
        let siteName = ad.messageType == .recommended ? L.chatMessage.recommendedTitle : L.chatMessage.sponsoredTitle
        let title = author.displayTitle
        guard !title.isEmpty, let body = ChatTextSpans(message: message.text, entities: plain.textEntities?.entities ?? [], fontSize: fontSize, color: textColor,
                                                      linkColor: linkColor, codeColor: textColor) else { return nil }
        let header = ChatTextSpans(segments: [.init(siteName, color: activity.main, font: .medium(fontSize)), .init("\n", font: .normal(.text)),
                                              .init(title, font: .medium(fontSize)), .init("\n", font: .normal(.text))], color: textColor, font: .normal(fontSize))
        let actionText = ChatTextSpans(buttonText, color: activity.main, font: .medium(.title))
        guard let action = centered(actionText) else { return nil }
        var whatThis: ChatHostSelectableText?
        if ad.canReport {
            guard let text = centered(ChatTextSpans(L.chat.adWhatThis, color: activity.main, font: .normal(.small))) else { return nil }
            whatThis = text
        }
        return Source(ad: ad, text: header.appending(body), activity: activity, actionText: actionText, action: action, whatThis: whatThis,
                      families: body.hasStyles ? .entities : [])
    }

    private static func centered(_ text: ChatTextSpans, maxWidth: CGFloat = 10_000) -> ChatHostSelectableText? {
        guard let line = ChatHostSelectableText(text, width: maxWidth, lines: 1, alignment: .center), line.host.lines.count == 1 else { return nil }
        return line
    }

    static func make(_ source: Source, blockWidth: CGFloat, selectText: PlatformColor, truncating: Bool = false) -> Self? {
        let maxWidth = min(blockWidth - insets.left - insets.right, 300)
        var source = source
        guard maxWidth > 0, let text = ChatHostSelectableText(source.text, width: maxWidth, lines: truncating ? maxLines : 0, mayItems: true,
                                                              alwaysStaticItems: true, selectText: selectText),
              text.host.lines.count <= maxLines, let first = text.host.lines.first else { return nil }
        if truncating, source.action.layoutSize.width > maxWidth {
            guard let action = centered(source.actionText, maxWidth: maxWidth) else { return nil }
            source.action = action
        }
        let firstLineWidth = ceil(first.trimmedWidth)
        guard source.action.layoutSize.width <= maxWidth else { return nil }
        return Self(source: source, maxWidth: maxWidth, text: text, firstLineWidth: firstLineWidth)
    }
}
