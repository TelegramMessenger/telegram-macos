import Cocoa
import Postbox
import TelegramCore
import TelegramTheme
import TGUIKit

extension ChatCompactCardGeometry {
    static let adTopOffset: CGFloat = 6

    static func ad(_ card: ChatCompactAdCard, rowWidth: CGFloat) -> Self {
        ad(contentSize: card.contentSize, rowWidth: rowWidth)
    }

    static func ad(contentSize content: CGSize, rowWidth: CGFloat) -> Self {
        let height = max(8, content.height + adTopOffset + Row.topOffset) + 3
        let layout = CGRect(x: Row.leftInset, y: 2, width: content.width + Row.innerInset, height: height - 4)
        let bubble = ChatRowGeometry.bubbleFrame(.init(rowWidth: rowWidth, layoutFrame: layout, leftInset: 0, isIncoming: true, isCenteredThread: false))
        let contentFrame = ChatRowGeometry.contentFrame(.init(offset: CGPoint(x: Row.leftInset, y: adTopOffset), size: content, bubbleFrame: bubble,
                                                              isBubbled: true, isIncoming: true, bubbleInset: Row.bubbleInset, additionInset: Row.additionInset))
        var stamp = ChatRowGeometry.Timestamp()
        stamp.rowWidth = rowWidth
        stamp.size = .zero
        stamp.rightInset = Row.rightInset
        stamp.topOffset = Row.topOffset
        stamp.bubbleFrame = bubble
        stamp.contentFrame = contentFrame
        stamp.isBubbled = true
        stamp.hasBubble = true
        stamp.isIncoming = true
        stamp.bubbleInset = Row.bubbleInset
        stamp.additionInset = Row.additionInset
        return Self(rowWidth: rowWidth, blockWidth: blockWidth(rowWidth: rowWidth), contentSize: content, rightFrames: nil, rightSize: .zero, height: height,
                    bubbleFrame: bubble, contentFrame: contentFrame, stampFrame: ChatRowGeometry.timestampFrame(stamp), drawable: true)
    }
}

extension ChatCompactCardGeometry {
    static let adListTopOffset: CGFloat = 4

    static func listAd(_ card: ChatCompactAdCard, rowWidth: CGFloat, isFull: Bool) -> Self {
        listAd(contentSize: card.contentSize, rowWidth: rowWidth, isFull: isFull)
    }

    static func listAd(contentSize content: CGSize, rowWidth: CGFloat, isFull: Bool) -> Self {
        let frame = CGRect(origin: CGPoint(x: Row.listLeftInset, y: adListTopOffset), size: content)
        let height = max(Row.rightHeight + 8, content.height + adListTopOffset + Row.listTopOffset + (isFull ? 2 : 0))
        let stamp = CGRect(x: rowWidth - Row.rightInset, y: Row.listTopOffset, width: 0, height: Row.rightHeight)
        return Self(rowWidth: rowWidth, blockWidth: listAdBlockWidth(rowWidth: rowWidth), contentSize: content, rightFrames: nil, rightSize: .zero, height: height,
                    bubbleFrame: .zero, contentFrame: frame, stampFrame: stamp, drawable: true)
    }

    static func listAdBlockWidth(rowWidth: CGFloat) -> CGFloat {
        Row.listBlockWidth(rowWidth: rowWidth, rightWidth: 0)
    }
}

extension ChatLoomDrawnWebpage {
    static func adFrame(_ card: ChatCompactAdCard, content: CGRect) -> CGRect {
        CGRect(origin: CGPoint(x: content.minX, y: content.minY + ChatHistoryMetrics.defaultContentInnerInset), size: card.webpageSize)
    }

    static func drawAd(_ card: ChatCompactAdCard, isBubbled: Bool, presentation: TelegramPresentationTheme, chrome: inout ChatLoomDrawnChrome) -> ChatLoomTextBubble? {
        let frame = adFrame(card, content: chrome.content)
        guard ChatLoomDrawnChrome.valid(frame) else { return nil }
        let activity = card.source.activity
        guard let bar = ChatLoomReplyBar.image(colors: activity, size: NSMakeSize(3, frame.height), scale: presentation.scaleFactor),
              chrome.element(.barBox("webpageBox", frame, color: activity.main.withAlphaComponent(0.1), radius: .cornerRadius, bar: bar,
                                     barFrame: CGRect(x: 0, y: 0, width: 3, height: frame.height))) else { return nil }
        chrome.anchor("webpage", frame)
        let container = card.contentRect.offsetBy(dx: frame.minX, dy: frame.minY)
        guard ChatLoomDrawnChrome.valid(CGRect(origin: container.origin, size: card.text.layoutSize)) else { return nil }
        chrome.families.formUnion(card.source.families)
        let body = ChatLoomTextBubble.Text(card.text, drawingSize: card.text.layoutSize, origin: container.origin)
        if let whatThis = card.source.whatThis {
            let color = activity.main
            let size = NSMakeSize(whatThis.layoutSize.width + 6, whatThis.layoutSize.height + 2)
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

    static func activateAd(_ anchor: String, ad: AdMessageAttribute, message: Message, interaction: ChatInteraction, morph: (() -> NSView?)?) -> Bool {
        let context = interaction.interactionContext
        switch anchor {
        case "webpage", "webpage:action":
            WPLayout.openAd(ad, context: context, chatInteraction: interaction)
            return true
        case "webpage:whatThis":
            guard let modal = ChatHistoryUIHooks.shared.makeFragmentAdsInfoController(context, message, interaction) else { return false }
            showModal(with: modal, for: context.window, morphSource: morph)
            return true
        case "webpage:adHide":
            WPLayout.hideAd(ad, context: context, chatInteraction: interaction)
            return true
        default:
            return false
        }
    }
}
