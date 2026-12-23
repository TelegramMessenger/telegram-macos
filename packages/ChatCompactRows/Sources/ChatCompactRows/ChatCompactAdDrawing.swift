import Foundation
import ChatCore
import ChatDrawnRows
import Postbox
import TelegramCore
import TelegramTheme
import InputDataUI

extension ChatCompactCardGeometry {
    public static func adBlockWidth(rowWidth: CGFloat, isBubbled: Bool) -> CGFloat { Row.block(rowWidth, list: !isBubbled) }

    public static func ad(_ content: CGSize, rowWidth: CGFloat, isBubbled: Bool, isFull: Bool) -> Self {
        Self(isBubbled ? "ad" : "listAd", row: rowWidth, incoming: true, size: content, details: ["full": .bool(isFull)])
    }
}

extension ChatLoomDrawnWebpage {
    public static func adFrame(_ card: ChatCompactAdCard, content: CGRect) -> CGRect {
        CGRect(origin: CGPoint(x: content.minX, y: content.minY + ChatHistoryMetrics.defaultContentInnerInset), size: card.webpageSize)
    }

    public static func drawAd(_ card: ChatCompactAdCard, isBubbled: Bool, presentation _: TelegramPresentationTheme, chrome: inout ChatLoomDrawnChrome) -> ChatLoomTextBubble? {
        let frame = adFrame(card, content: chrome.content)
        guard ChatLoomDrawnChrome.valid(frame) else { return nil }
        let activity = card.source.activity
        guard let bar = ChatLoomReplyBar(colors: activity, frame: CGRect(x: 0, y: 0, width: 3, height: frame.height)),
              chrome.element(.barBox("webpageBox", frame, color: activity.main.withAlphaComponent(0.1), radius: .cornerRadius, bar: bar)) else { return nil }
        chrome.anchor("webpage", frame)
        let container = card.contentRect.offsetBy(dx: frame.minX, dy: frame.minY)
        guard ChatLoomDrawnChrome.valid(CGRect(origin: container.origin, size: card.text.layoutSize)) else { return nil }
        chrome.families.formUnion(card.source.families)
        let body = ChatLoomTextBubble.Text(card.text, drawingSize: card.text.layoutSize, origin: container.origin)
        if let whatThis = card.source.whatThis {
            let color = activity.main
            let size = CGSize(width: whatThis.layoutSize.width + 6, height: whatThis.layoutSize.height + 2)
            let rect = CGRect(x: container.minX + card.firstLineWidth + 5, y: container.minY + 1, width: size.width, height: size.height)
            guard ChatLoomDrawnChrome.valid(rect),
                  chrome.element(.rect("wpWhatThis", rect, color: color.withAlphaComponent(0.2), radius: rect.height / 2)) else { return nil }
            let origin = CGPoint(x: rect.minX + round((rect.width - whatThis.layoutSize.width) / 2), y: rect.minY + round((rect.height - whatThis.layoutSize.height) / 2))
            guard chrome.add("wpw", whatThis, at: origin) != nil else { return nil }
            chrome.anchor("webpage:whatThis", rect)
        }
        let action = card.source.action
        let rect = CGRect(x: container.minX, y: container.minY + container.height - actionHeight + ChatCompactAdCard.imageTop * 2,
                          width: container.width, height: actionHeight)
        guard ChatLoomDrawnChrome.valid(rect) else { return nil }
        let geometry = actionGeometry(width: rect.width, textSize: action.layoutSize, iconSize: nil)
        guard chrome.element(.rect("wpActionBorder", geometry.border.offsetBy(dx: rect.minX, dy: rect.minY), color: activity.main.withAlphaComponent(0.1))),
              chrome.add("wpa", action, at: CGPoint(x: rect.minX + geometry.text.x, y: rect.minY + geometry.text.y)) != nil else { return nil }
        chrome.anchor("webpage:action", rect)
        guard ChatLoomDrawnWebpageMedia.addAdSettings(isFragment: card.source.ad.canReport, isBubbled: isBubbled, card: frame, to: &chrome) else { return nil }
        return chrome.bubble(body: body, bodyRole: .other)
    }

    public static func activateAd(_ anchor: String, ad: AdMessageAttribute, message: Message, interaction: ChatInteraction, morph: (() -> ModalMorphRegion?)?) -> Bool {
        let context = interaction.interactionContext
        switch anchor {
        case "webpage", "webpage:action":
            WPLayout.openAd(ad, context: context, chatInteraction: interaction)
            return true
        case "webpage:whatThis":
            ChatHistoryUIHooks.shared.showFragmentAdsInfo(context, message, interaction, morph.map { .region($0) } ?? .automatic)
            return true
        case "webpage:adHide":
            WPLayout.hideAd(ad, context: context, chatInteraction: interaction)
            return true
        default:
            return false
        }
    }
}
