import Cocoa
import ChatHistoryModel
import ColorPalette
import CoreText
import InlineStickerLayer
import Localization
import LoomUI
import Postbox
import TelegramContext
import TelegramCore
import TelegramTheme
import TGUIKit

struct ChatCompactAdCard {
    struct Source {
        let ad: AdMessageAttribute
        let string: NSAttributedString
        let activity: PeerNameColors.Colors
        var action: ChatHostSelectableText
        let whatThis: ChatHostSelectableText?
        let families: ChatLoomBubbleFamilies
    }

    static let insets = NSEdgeInsets(left: 8.0, right: 6, top: 3, bottom: 5)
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

    static func handles(_ message: Message) -> Bool {
        guard let ad = message.adAttribute, !ad.hasContentMedia, message.media.isEmpty, message.forwardInfo == nil,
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

    static func source(_ message: Message, interaction: ChatInteraction, presentation: TelegramPresentationTheme, isBubbled: Bool) -> Source? {
        guard handles(message), let ad = message.adAttribute, let buttonText = ad.previewButtonText, let author = message.author else { return nil }
        let context = interaction.interactionContext
        guard presentation.chat.webPreviewPattern(message) == nil else { return nil }
        let activity = presentation.chat.webPreviewActivity(context.peerNameColors, message: message, account: context.account, bubbled: isBubbled)
        let textColor = presentation.chat.textColor(true, isBubbled)
        let linkColor = presentation.chat.linkColor(true, isBubbled)
        let fontSize = presentation.fontSize
        let string = NSMutableAttributedString()
        let siteName = ad.messageType == .recommended ? L.chatMessage.recommendedTitle : L.chatMessage.sponsoredTitle
        string.append(.initialize(string: siteName, color: activity.main, font: .medium(.text)))
        string.append(string: "\n", font: .normal(.text))
        let title = author.displayTitle
        guard !title.isEmpty else { return nil }
        _ = string.append(string: title, color: textColor, font: .medium(fontSize))
        _ = string.append(string: "\n")
        let attributed = ChatMessageEntities.applyMessageEntities(with: [TextEntitiesMessageAttribute(entities: message.textEntities?.entities ?? [])], for: message.text,
                                                              message: nil, context: context, fontSize: fontSize, openInfo: interaction.openInfo,
                                                              textColor: textColor, linkColor: linkColor, monospacedPre: textColor, monospacedCode: textColor,
                                                              isDark: false, bubbled: false).mutableCopy() as! NSMutableAttributedString
        InlineStickerItem.apply(to: attributed, associatedMedia: message.associatedMedia, entities: message.textEntities?.entities ?? [], isPremium: true, offset: 0)
        string.insert(attributed, at: string.length)
        guard let families = bodyFamilies(string), let action = centered(.initialize(string: buttonText, color: activity.main, font: .medium(.title))) else { return nil }
        var whatThis: ChatHostSelectableText?
        if ad.canReport {
            guard let text = centered(.initialize(string: L.chat.adWhatThis, color: activity.main, font: .normal(.small))) else { return nil }
            whatThis = text
        }
        return Source(ad: ad, string: string, activity: activity, action: action, whatThis: whatThis, families: families)
    }

    private static func bodyFamilies(_ string: NSAttributedString) -> ChatLoomBubbleFamilies? {
        let entities: Set<String> = [TextInputAttributes.bold.rawValue, TextInputAttributes.italic.rawValue]
        var used: ChatLoomBubbleFamilies = []
        var supported = true
        string.enumerateAttributes(in: NSRange(location: 0, length: string.length), options: .longestEffectiveRangeNotRequired) { attributes, _, stop in
            for key in attributes.keys {
                let name = key.rawValue
                if ChatLoomTextBubble.AttributeKeys.base.contains(name) { continue }
                if ChatLoomTextBubble.AttributeKeys.links.contains(name) {
                    used.insert(.links)
                } else if entities.contains(name) {
                    used.insert(.entities)
                } else {
                    supported = false
                    stop.pointee = true
                    return
                }
            }
        }
        return supported ? used : nil
    }

    private static func centered(_ string: NSAttributedString, maxWidth: CGFloat = 10_000) -> ChatHostSelectableText? {
        guard let base = ChatCompactTextLayout.body(string, maxWidth: maxWidth, maxLines: 1), base.lines.count == 1 else { return nil }
        let origins = zip(base.lines, base.origins).map { line, origin in
            CGPoint(x: CGFloat(CTLineGetPenOffsetForFlush(line, 0.5, Double(base.size.width))), y: origin.y)
        }
        guard let host = LoomHostTextLayout(lines: base.lines, origins: origins, size: base.size, lineHeight: base.lineHeight, string: string,
                                            paletteIdentity: 0, supported: true) else { return nil }
        return ChatHostSelectableText(host: host, string: string, interactions: TextViewInteractions(), mayItems: false)
    }

    static func make(_ source: Source, blockWidth: CGFloat, selectText: NSColor, truncating: Bool = false) -> Self? {
        let maxWidth = min(blockWidth - insets.left - insets.right, 300)
        var source = source
        guard maxWidth > 0, let host = ChatCompactTextLayout.body(source.string, maxWidth: maxWidth, maxLines: truncating ? maxLines : nil), host.lines.count <= maxLines,
              let first = host.lines.first else { return nil }
        if truncating, source.action.layoutSize.width > maxWidth {
            guard let action = centered(source.action.attributedString, maxWidth: maxWidth) else { return nil }
            source.action = action
        }
        let firstLineWidth = first.chatTrimmedWidth
        let text = ChatHostSelectableText(host: host, string: source.string, interactions: TextViewInteractions(), mayItems: true, alwaysStaticItems: true,
                                          selectText: selectText)
        guard source.action.layoutSize.width <= maxWidth else { return nil }
        return Self(source: source, maxWidth: maxWidth, text: text, firstLineWidth: firstLineWidth)
    }
}
