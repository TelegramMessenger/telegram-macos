import LoomCore; import PlatformServices
import Foundation
import InputDataUI
import InputTextView
import LoomUI; import FoundationUtils; import Colors
import ChatInputText
import Postbox
import TelegramCore
import ChatModeTypes
import ColorPalette
import SwiftSignalKit
import InstantPageRendering
import Strings
import TelegramContext
import TelegramLinks
import TelegramMedia
import TelegramTheme
import TelegramUtils
import InlineStickerLayer


public struct WPLayoutPresentation {
    public let text: PlatformColor
    public let activity: PeerNameColors.Colors
    public let link: PlatformColor
    public let selectText: PlatformColor
    public let renderType: ChatItemRenderType
    public let pattern: Int64?

    public init(text: PlatformColor, activity: PeerNameColors.Colors, link: PlatformColor, selectText: PlatformColor, renderType: ChatItemRenderType, pattern: Int64?) {
        self.text = text
        self.activity = activity
        self.link = link
        self.selectText = selectText
        self.renderType = renderType
        self.pattern = pattern
    }
}

public extension AdMessageAttribute {
    var previewButtonText: String? {
        buttonText.trimmed.isEmpty ? nil : buttonText
    }
}

open class WPLayout: Equatable {
    public let content:TelegramMediaWebpageLoadedContent
    public let parent:Message
    public let context: any AccountContextProtocol
    public weak var historyModel: ChatLoomHistoryModel?

    public private(set) var size:NSSize = NSZeroSize
    public private(set) var contentRect:NSRect = NSZeroRect
    
    public private(set) var textLayout: TelegramTextLayout?
    public private(set) var textCutout: NSSize?
    private var textWidth: CGFloat = 0
    private let previewText: ChatTextSpans.Paragraph
    private let textInteractions: TextViewInteractions
    private let spoilerColor = PresentationTheme.current.colors.text
    private let mayCopyText: Bool

    public let hasText: Bool
    
    public var insets: PlatformEdgeInsets = PlatformEdgeInsets(top: 3, left: 8.0, bottom: 5, right: 6)
    public var imageInsets: PlatformEdgeInsets = PlatformEdgeInsets(top: 3, left: 0, bottom: 0, right: 0)
    
    public var mediaCount: Int? {
        if let instantPage = content.instantPage, isGalleryAssemble, content.type == "telegram_album" {
            for block in instantPage._parse().blocks.reversed() {
                switch block {
                case let .slideshow(items, _), let .collage(items, _):
                    return items.count == 1 ? nil : items.count
                default:
                    continue
                }
            }
        }
        return nil
    }
    
    public var webPage: TelegramMediaWebpage {
        if let game = parent.anyMedia as? TelegramMediaGame {
            return TelegramMediaWebpage(webpageId: MediaId(namespace: 0, id: arc4random64()), content: .Loaded(TelegramMediaWebpageLoadedContent.init(url: "", displayUrl: "", hash: 0, type: "game", websiteName: game.title, title: nil, text: game.description, embedUrl: nil, embedType: nil, embedSize: nil, duration: nil, author: nil, isMediaLargeByDefault: nil, imageIsVideoCover: false, image: game.image, file: game.file, story: nil, attributes: [], instantPage: nil)))
        }
        return parent.anyMedia as! TelegramMediaWebpage
    }
    
    public let presentation: WPLayoutPresentation
    public let chatInteraction: ChatInteraction
    
    private var _approximateSynchronousValue: Bool = false
    public var approximateSynchronousValue: Bool {
        let result = _approximateSynchronousValue
        _approximateSynchronousValue = false
        return result
    }
    public let adAttribute: AdMessageAttribute?
    public let uniqueGift: StarGift.UniqueGift?
    
    public init(with content:TelegramMediaWebpageLoadedContent, context: any AccountContextProtocol, chatInteraction:ChatInteraction, parent:Message, fontSize: CGFloat, presentation: WPLayoutPresentation, approximateSynchronousValue: Bool, mayCopyText: Bool, entities: [MessageTextEntity]? = nil, adAttribute: AdMessageAttribute? = nil, uniqueGift: StarGift.UniqueGift? = nil) {
        self.content = content
        self.context = context
        self.uniqueGift = uniqueGift
        self.presentation = presentation
        self.chatInteraction = chatInteraction
        self.mayCopyText = mayCopyText
        self.parent = parent
        self.adAttribute = adAttribute
        self._approximateSynchronousValue = approximateSynchronousValue
        
        let texts = WPLayout.texts(content: content, parent: parent, context: context, openInfo: chatInteraction.openInfo)
        self.action_text = texts?["action"]?.asString
        let siteName = texts?["site"]?.asString
        var text = content.type != "telegram_background" ? content.text?.trimmed : nil
        if text == nil, let story = content.story, case let .item(item)? = parent.associatedStories[story.storyId]?.get(Stories.StoredItem.self) {
            text = item.text.prefixWithDots(100)
        }
        let title = content.type != "telegram_background" ? texts?["title"]?.asString : nil
        let body = uniqueGift == nil && content.type != "telegram_auction" ? text : nil
        let wname = content.websiteName?.lowercased() ?? ""
        var parsing: [MessageTextEntityType] = [.Url]
        if wname == "instagram" || wname == "twitter" {
            parsing = [.Url, .Mention, .Hashtag]
        }
        let spans = WPLayout.previewSpans(site: siteName, title: title, separatesBody: text != nil, body: body, entities: entities ?? [],
                                          parent: parent, context: context, chatInteraction: chatInteraction, fontSize: fontSize, presentation: presentation,
                                          parsing: adAttribute == nil ? parsing : nil, dotInMention: wname == "instagram")
        let length = (spans.string as NSString).length
        if length > 0 {
            let interactions: TextViewInteractions = LinkHooks.shared.globalLinkExecutor()
            interactions.resolveLink = { value in
                guard let link = value as? ChatHistoryInAppLinkValue else { return nil }
                if case let .external(url, _) = link.chatHistoryInAppLink,
                   let expanded = WPLayout.socialLink(url, site: wname, opening: false) {
                    return expanded
                }
                return link.link
            }
            interactions.processURL = { value in
                if var link = value as? ChatHistoryInAppLinkValue {
                    if case let .external(url, _) = link.chatHistoryInAppLink {
                        if let expanded = WPLayout.socialLink(url, site: wname, opening: true) {
                            link = ChatHistoryLink.external(link: expanded, false)
                        } else if wname != "instagram" && wname != "twitter" {
                            link = ChatHistoryLink.inApp(for: url.nsstring, context: context, openInfo: chatInteraction.openInfo, confirm: false)
                        }
                    }
                    if let adAttribute {
                        chatInteraction.markAdAction(adAttribute.opaqueId, adAttribute.hasContentMedia)
                        ChatHistoryLink.execute(inapp: link)
                    } else {
                        chatInteraction.processMessageLink(link, messageId: parent.id)
                    }
                }
            }

            textInteractions = interactions
        } else {
            textInteractions = TextViewInteractions()
        }
        hasText = length > 0
        previewText = spans.paragraph
    }

    public static func previewSpans(site: String?, title: String?, separatesBody: Bool, body: String?, entities: [MessageTextEntity], parent: Message,
                                    context: any AccountContextProtocol, chatInteraction: ChatInteraction, fontSize: CGFloat, presentation: WPLayoutPresentation,
                                    parsing: [MessageTextEntityType]?, dotInMention: Bool) -> ChatTextSpans {
        var head: [ChatTextSpans.Segment] = []
        if let site {
            head.append(.init(site, color: presentation.activity.main, font: .medium(.text)))
            head.append(.init("\n", font: .normal(.text)))
        }
        if let title {
            head.append(.init(title, color: presentation.text, font: .medium(fontSize)))
            if separatesBody { head.append(.init("\n", font: .normal(.text))) }
        }
        var spans = ChatTextSpans(segments: head, color: presentation.text, font: .normal(fontSize))
        if let body {
            let openInfo = chatInteraction.openInfo
            let blocks = ChatTextSpans.Blocks(quote: .init(main: theme.colors.accent), code: theme.chat.bubble(false, false).activity, pre: presentation.text,
                                              isDark: theme.colors.isDark)
            spans = spans.appending(ChatMessageEntities.entitySpans(body, entities: entities, message: nil, context: context, fontSize: fontSize, textColor: presentation.text,
                                                                    linkColor: presentation.link, codeColor: presentation.text, emoji: .embedded(parent.associatedMedia),
                                                                    blocks: blocks) { type, text in
                ChatMessageEntities.linkValue(type, text: text, message: nil, context: context, openInfo: openInfo, botCommand: { _ in }, hashtag: { _ in },
                                              applyProxy: { _ in }, openBank: { _ in }, openPhoneNumber: nil, openTonAddress: nil, confirm: true)
            })
        }
        guard let parsing else { return spans }
        let detected = detectedTextLinks(in: spans.string, mentions: parsing.contains(.Mention), hashtags: parsing.contains(.Hashtag), commands: parsing.contains(.BotCommand), dotInMention: dotInMention).compactMap { link -> (range: NSRange, value: Any)? in
            link.range.location == NSNotFound ? nil : (link.range, ChatHistoryLink.external(link: link.text, false))
        }
        return spans.overlaying(links: detected, color: presentation.link) ?? spans
    }

    public func measureText(width: CGFloat, cutout: NSSize? = nil) {
        let width = width == 0 ? textWidth : width
        guard hasText, textLayout == nil || textWidth != width || textCutout != cutout else { return }
        textWidth = width
        textCutout = cutout
        textLayout = previewText.layout(width: width, lineLimit: 10, cutouts: .init(topTrailing: cutout)).selectable(interactions: textInteractions, mayItems: mayCopyText, alwaysStaticItems: true, strokeLinks: presentation.renderType == .bubble || presentation.link == presentation.text, spoilerColor: spoilerColor, selectText: presentation.selectText, replacing: textLayout)
    }

    private static func socialLink(_ url: String, site: String, opening: Bool) -> String? {
        let host: String
        let hashtagPath: String
        switch site {
        case "instagram":
            host = "https://instagram.com/"
            hashtagPath = "explore/tags/"
        case "twitter":
            host = opening ? "https://x.com/" : "https://twitter.com/"
            hashtagPath = "hashtag/"
        default:
            return nil
        }
        if url.hasPrefix("@") {
            return host + url.nsstring.substring(from: 1)
        }
        if url.hasPrefix("#") {
            return host + hashtagPath + url.nsstring.substring(from: 1)
        }
        return nil
    }
    
    open var isMediaClickable: Bool {
       return true
    }
    
    public var isStory: Bool {
        return content.story != nil
    }
    
    public func openStory() {
        if let story = content.story {
            chatInteraction.openStory(parent.id, story.storyId)
        }
    }
    
    public var isGalleryAssemble: Bool {
        if content.story != nil || content.embedType == "iframe" {
            return false
        }
        if content.type == "photo" || content.text == nil || ["instagram", "twitter", "telegram"].contains(content.websiteName?.lowercased()) {
            return !content.url.isEmpty && content.type != "telegram_background" && content.type != "telegram_theme"
        }
        return content.type == "telegram_album"
    }
    
    public var wallpaper: ChatHistoryInAppLinkValue? {
        if content.type == "telegram_background" {
            return ChatHistoryLink.inApp(for: content.url as NSString, context: context)
        }
        return nil
    }
    public var isPatternWallpaper: Bool {
        return content.file?.mimeType == "application/x-tgwallpattern"
    }
    
    public var themeLink: ChatHistoryInAppLinkValue? {
        if content.type == "telegram_theme" {
            return ChatHistoryLink.inApp(for: content.url as NSString, context: context)
        }
        return nil
    }
    
    public var isTheme: Bool {
        return content.type == "telegram_theme" && (content.file != nil || content.isCrossplatformTheme)
    }
    
    public var isAuction: Bool {
        return content.type == "telegram_auction"
    }
    
    public var auctionAttribute: TelegramMediaWebpageGiftAuctionAttribute? {
        for case let .giftAuction(attribute) in content.attributes {
            return attribute
        }
        return nil
    }
    
    public private(set) var oldWidth:CGFloat = 0
    
    open func measure(width: CGFloat)  {
        
    }
    
    public func layout(with size:NSSize) -> Void {
        
        var size = NSMakeSize(hasInstantPage ? max(size.width, 160) : size.width, size.height + (action_text != nil ? 39 : 0))
        
        if uniqueGift != nil {
            size.height += 50
        }
        
        self.contentRect = NSMakeRect(insets.left, insets.top, size.width, size.height)
        self.size = NSMakeSize(size.width + insets.left + insets.right, size.height + insets.bottom + insets.top)
    }
    
    public private(set) var action_text: String?

    private static let textsDocument = ChatPresentationDocument("chat.webpage.texts")

    private static func texts(content: TelegramMediaWebpageLoadedContent, parent: Message, context: any AccountContextProtocol, openInfo: @escaping (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void) -> LoomRecord? {
        var facts: [String: Value] = [
            "type": content.type.map(Value.string) ?? .null,
            "website": content.websiteName.map(Value.string) ?? .null,
            "title": (content.title ?? content.author).map(Value.string) ?? .null,
            "isAd": .bool(parent.adAttribute != nil),
            "ad": parent.adAttribute?.previewButtonText.map(Value.string) ?? .null,
            "instantPage": .bool(hasInstantPage(content)),
            "wallpaper": .bool(content.type == "telegram_background"),
            "theme": .bool(content.type == "telegram_theme" && (content.file != nil || content.isCrossplatformTheme)),
        ]
        for attribute in content.attributes {
            if case .starGift = attribute { facts["gift"] = .string("starGift"); break }
            if case .giftAuction = attribute { facts["gift"] = .string("giftAuction"); break }
        }
        for case let .giftAuction(auction) in content.attributes {
            if let start = auction.gift.generic?.auctionStartDate, start > context.timestamp {
                facts["upcomingAuction"] = .bool(true)
            }
        }
        switch ChatHistoryLink.inApp(for: content.url.nsstring, context: context, messageId: parent.id, openInfo: openInfo).chatHistoryInAppLink {
        case let .followResolvedName(_, _, postId, _, _, action, _):
            facts["link"] = .string("followResolvedName")
            facts["post"] = .bool((postId ?? 0) > 0)
            switch action {
            case let .joinVoiceChat(hash)?:
                facts["linkAction"] = .string("joinVoiceChat")
                facts["speaker"] = .bool(hash != nil)
            case .makeWebview?: facts["linkAction"] = .string("makeWebview")
            case .source?, nil: facts["linkAction"] = .string("source")
            default: facts["linkAction"] = .string("other")
            }
        case .folder: facts["link"] = .string("folder")
        case .story: facts["link"] = .string("story")
        case .boost: facts["link"] = .string("boost")
        case .comments: facts["link"] = .string("comments")
        case .botInvite: facts["link"] = .string("botInvite")
        case .joinchat: facts["link"] = .string("joinchat")
        default: break
        }
        return textsDocument.record("texts", facts)
    }
    
    public func premiumBoarding() {
        Self.hideAd(adAttribute, context: context, chatInteraction: chatInteraction)
    }

    public static func hideAd(_ adAttribute: AdMessageAttribute?, context: any AccountContextProtocol, chatInteraction: ChatInteraction) {
        if context.isPremium, let opaqueId = adAttribute?.opaqueId {
            _ = context.engine.accountData.updateAdMessagesEnabled(enabled: false).startStandalone()
            chatInteraction.removeAd(opaqueId)
            LoomAppUI.toast(L.chat.disableAdTooltip, for: context.window)
        } else {
            AppActions.perform(.featureShowPremiumBoarding, context, (context.window, .noAds, true, nil, nil))
        }
    }

    public static func openAd(_ adAttribute: AdMessageAttribute, context: any AccountContextProtocol, chatInteraction: ChatInteraction) {
        let link: ChatHistoryInAppLinkValue = ChatHistoryLink.inApp(for: adAttribute.url.nsstring, context: context, openInfo: chatInteraction.openInfo)
        ChatHistoryLink.execute(inapp: link)
        chatInteraction.markAdAction(adAttribute.opaqueId, adAttribute.hasContentMedia)
    }
    
    public var isLeadingMedia: Bool {
        return content.type == "telegram_ad" && content.isMediaLargeByDefault == true
    }
    
    public func invokeAction(morphRegion: (() -> ModalMorphRegion?)? = nil) {
        if let uniqueGift {
            let context = self.context
            _ = chatInteraction.messageWait(context.engine.payments.getUniqueStarGift(slug: uniqueGift.slug), on: parent.id)?.start(next: { gift in
                ChatNavigationHooks.shared.showCollectibleGift(context, gift, nil, nil, false, morphRegion)
            }, error: { error in
                switch error {
                case .alreadyBurned:
                    LoomAppUI.toast(L.chatService.giftUsedForCrafting, for: context.window)
                default:
                    LoomAppUI.toast(L.unscoped.unknownError, for: context.window)
                }
            })
            return
        }
        if self.hasInstantPage {
            self.chatInteraction.reportFeedEvent?(self.parent.id, .openInstantView)
            ChatNavigationHooks.shared.openBrowserTab(context, .instantView(url: self.content.url, webPage: parent.media[0] as! TelegramMediaWebpage, anchor: nil))
        } else if let proxyConfig = self.proxyConfig {
            ChatNavigationHooks.shared.applyExternalProxy(proxyConfig, context.sharedContext.accountManager)
        } else if let adAttribute = parent.adAttribute {
            Self.openAd(adAttribute, context: context, chatInteraction: chatInteraction)
        } else {
            let link = ChatHistoryLink.inApp(for: self.content.url.nsstring, context: context, messageId: parent.id, openInfo: chatInteraction.openInfo)
            let region = morphRegion.map { source in
                { source().map { InteractionContentAnchor.Region(view: $0.view, rect: $0.rect) } }
            }
            LoomModalMorphContext.withRegion(region) {
                self.chatInteraction.processMessageLink(link, messageId: self.parent.id)
            }
        }
    }
    
    public var hasInstantPage: Bool {
        WPLayout.hasInstantPage(content)
    }

    private static func hasInstantPage(_ content: TelegramMediaWebpageLoadedContent) -> Bool {
        guard let instantPage = content.instantPage, !["instagram", "twitter"].contains(content.websiteName?.lowercased()), content.type != "telegram_album" else {
            return false
        }
        let blocks = instantPage._parse().blocks
        if blocks.count == 3 {
            switch blocks[2] {
            case let .collage(_, caption), let .slideshow(_, caption):
                return instantPageText(caption.text, styleStack: InstantPageTextStyleStack()).length > 0
            default:
                break
            }
        }
        return true
    }
    
    public var isStickerPreview: Bool {
        return content.attributes.contains { attribute in
            switch attribute {
            case .stickerPack, .giftCollection, .aiTextStyle:
                return true
            default:
                return false
            }
        }
    }

    public var stickerFiles: [TelegramMediaFile] {
        for attr in content.attributes {
            switch attr {
            case let .stickerPack(attribute):
                return attribute.files
            case let .giftCollection(attr):
                return attr.files
            default:
                break
            }
        }
        return []
    }

    public var aiTextStyleEmojiFileId: Int64? {
        for case let .aiTextStyle(attribute) in content.attributes {
            return attribute.emojiFileId
        }
        return nil
    }
    
    public var proxyConfig: ProxyServerSettings? {
        return proxySettings(from: content.url).0
    }
    
}

public func ==(lhs:WPLayout, rhs:WPLayout) -> Bool {
    return lhs.content == rhs.content
}
