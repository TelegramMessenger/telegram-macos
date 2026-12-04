import Cocoa
import ChatHistoryModel
import Localization
import Postbox
import TelegramCore
import TelegramTheme
import TGUIKit

struct ChatCompactAdPreview {
    let ad: AdMessageAttribute
    let layout: WPLayout
    let width: CGFloat

    var contentSize: CGSize {
        CGSize(width: layout.size.width, height: layout.size.height + ChatHistoryMetrics.defaultContentInnerInset)
    }

    static func content(_ message: Message, ad: AdMessageAttribute) -> TelegramMediaWebpageLoadedContent {
        let siteName = ad.messageType == .recommended ? L.chatMessage.recommendedTitle : L.chatMessage.sponsoredTitle
        let image: TelegramMediaImage? = (message.media.first as? TelegramMediaImage).flatMap { image in
            guard let dimensions = largestImageRepresentation(image.representations)?.dimensions,
                  dimensions.width > 0, dimensions.height > 0 else { return nil }
            return image
        }
        let file = message.media.first as? TelegramMediaFile
        return TelegramMediaWebpageLoadedContent(url: "", displayUrl: "", hash: 0, type: "telegram_ad", websiteName: siteName, title: message.author?.displayTitle,
                                                  text: message.text, embedUrl: nil, embedType: nil, embedSize: nil, duration: nil, author: nil,
                                                  isMediaLargeByDefault: ad.hasContentMedia && (image != nil || file != nil), imageIsVideoCover: false,
                                                  image: image, file: file, story: nil, attributes: [], instantPage: nil)
    }

    static func layout(_ message: Message, ad: AdMessageAttribute, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme,
                       isBubbled: Bool) -> WPLayout {
        let context = interaction.interactionContext
        let content = content(message, ad: ad)
        let chat = presentation.chat
        let wp = WPLayoutPresentation(text: chat.textColor(true, isBubbled),
                                      activity: chat.webPreviewActivity(context.peerNameColors, message: message, account: context.account, bubbled: isBubbled),
                                      link: chat.linkColor(true, isBubbled), selectText: chat.selectText(true, isBubbled),
                                      ivIcon: chat.instantPageIcon(true, isBubbled, presentation: presentation), renderType: isBubbled ? .bubble : .list,
                                      pattern: chat.webPreviewPattern(message))
        let downloadSettings = entry.additionalData.automaticDownload.settings
        let entities = message.textEntities?.entities
        if content.isMediaLargeByDefault == true {
            return WPMediaLayout(with: content, context: context, chatInteraction: interaction, parent: message, fontSize: presentation.fontSize, presentation: wp,
                                 approximateSynchronousValue: false, downloadSettings: downloadSettings, autoplayMedia: entry.autoplayMedia,
                                 theme: presentation, mayCopyText: true, entities: entities, adAttribute: ad)
        }
        return WPArticleLayout(with: content, context: context, chatInteraction: interaction, parent: message, fontSize: presentation.fontSize, presentation: wp,
                               approximateSynchronousValue: false, downloadSettings: downloadSettings, autoplayMedia: entry.autoplayMedia,
                               theme: presentation, mayCopyText: true, entities: entities, adAttribute: ad)
    }

    static func width(blockWidth: CGFloat) -> CGFloat {
        min(blockWidth, ChatCompactRowGeometry.webpageBlockWidth)
    }

    static func make(_ layout: WPLayout, ad: AdMessageAttribute, blockWidth: CGFloat) -> Self? {
        let width = width(blockWidth: blockWidth)
        guard width > layout.insets.left + layout.insets.right else { return nil }
        layout.measure(width: width)
        guard ChatLoomDrawnWebpage.eligible(layout), layout.size.width > 0, layout.size.height > 0 else { return nil }
        return Self(ad: ad, layout: layout, width: width)
    }

    func draw(message: Message, host: ChatLoomWebpageHost, isBubbled: Bool, scale: CGFloat, chrome: inout ChatLoomDrawnChrome) -> ChatLoomTextBubble? {
        let frame = CGRect(origin: CGPoint(x: chrome.content.minX, y: chrome.content.minY + ChatHistoryMetrics.defaultContentInnerInset), size: layout.size)
        let base = chrome
        if !ChatLoomDrawnWebpage.add(layout, frame: frame, message: message, host: host, scale: scale, to: &chrome) {
            chrome = base
            guard ChatLoomDrawnWebpage.add(layout, frame: frame, message: message, host: host, scale: scale, drawsPattern: false, to: &chrome) else { return nil }
        }
        chrome.families.insert(.webpage)
        guard ChatLoomDrawnWebpageMedia.addAdSettings(isFragment: ad.canReport, isBubbled: isBubbled, card: frame, to: &chrome),
              let index = chrome.extras.parts.firstIndex(where: { $0.suffix == "wpt" }) else { return nil }
        let body = chrome.extras.parts.remove(at: index).text
        return chrome.bubble(body: body)
    }

    func activate(_ anchor: String, message: Message, interaction: ChatInteraction, morph: (() -> NSView?)?) -> Bool {
        switch anchor {
        case "webpage:whatThis", "webpage:adHide":
            return ChatLoomDrawnWebpage.activateAd(anchor, ad: ad, message: message, interaction: interaction, morph: morph)
        default:
            return ChatLoomDrawnRichActions.webpage(anchor, layout: layout, morph: morph ?? { nil })
        }
    }
}
