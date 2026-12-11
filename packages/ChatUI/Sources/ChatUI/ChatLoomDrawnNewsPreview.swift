import Cocoa
import ChatHistoryModel
import LoomCore
import LoomUI
import Postbox
import TelegramCore
import TelegramTheme
import TGUIKit

final class ChatLoomDrawnNewsPreviewHost: ChatLoomWebpageHost {
    let webpageLayout: WPLayout?

    init(_ layout: WPLayout) {
        self.webpageLayout = layout
    }
}

enum ChatLoomDrawnNewsPreview {
    struct Part {
        let text: LoomHostTextLayout
        let origin: CGPoint
    }

    struct Prepared {
        let size: CGSize
        let parts: [Part]
        let under: [Value]
        let over: [Value]
        let anchors: [(id: String, frame: CGRect)]
        let links: [String: ChatLoomTextBubble.Link]
    }

    private static let drawnKinds: Set<String> = ["r", "i", "rb"]

    static func layout(_ message: Message, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme) -> WPArticleLayout? {
        guard message.adAttribute == nil, case let .content(loaded)? = ChatCompactTextEntry.webpage(message, entry: entry, interaction: interaction) else { return nil }
        let preview = ChatWebpagePreview(loaded, message: message)
        guard preview.kind == .article else { return nil }
        let context = interaction.interactionContext
        let isIncoming = message.isIncoming(context.account, false)
        let chat = presentation.chat
        let wp = WPLayoutPresentation(text: chat.textColor(isIncoming, false),
                                      activity: chat.webPreviewActivity(context.peerNameColors, message: message, account: context.account, bubbled: false),
                                      link: chat.linkColor(isIncoming, false), selectText: chat.selectText(isIncoming, false),
                                      ivIcon: chat.instantPageIcon(isIncoming, false, presentation: presentation), renderType: .list,
                                      pattern: chat.webPreviewPattern(message))
        let mayCopy = !message.isCopyProtected(cachedData: interaction.presentation.cachedData)
        let layout = WPArticleLayout(with: preview.content, context: context, chatInteraction: interaction, parent: message, fontSize: presentation.fontSize, presentation: wp,
                                     approximateSynchronousValue: false, downloadSettings: entry.additionalData.automaticDownload.settings, autoplayMedia: entry.autoplayMedia,
                                     theme: presentation, mayCopyText: mayCopy)
        guard layout.groupLayout == nil, layout.auctionAttribute == nil, !layout.isStickerPreview, !layout.isLoadingStory,
              layout.mediaCount == nil, layout.wallpaper == nil, !layout.isTheme, layout.content.crossplatformPalette == nil else { return nil }
        return layout
    }

    static func prepare(_ layout: WPArticleLayout, message: Message, host: ChatLoomWebpageHost, scale: CGFloat) -> Prepared? {
        let size = layout.size
        guard ChatLoomDrawnWebpage.eligible(layout), ChatLoomDrawnRecord.validRect(CGRect(origin: .zero, size: size)),
              let backdrop = ChatLoomBubbleBackdrop.list(width: size.width, height: size.height) else { return nil }
        var chrome = ChatLoomDrawnChrome(rowItem: nil, rowContext: nil, width: size.width, textOffset: 0, backdrop: backdrop, content: CGRect(origin: .zero, size: size),
                                         stamp: .zero, time: nil, edit: nil, state: nil, read: nil, fillMode: ChatLoomTextBubble.stretchFill, families: [])
        guard ChatLoomDrawnWebpage.add(layout, frame: CGRect(origin: .zero, size: size), message: message, host: host, scale: scale, to: &chrome) else { return nil }
        if layout.isFullImageSize, let media = chrome.extras.anchors.last(where: { $0.id == "webpage:media" })?.frame,
           let icon = ChatMediaUIHooks.externalVideoPlayIcon(layout.content) {
            guard chrome.element(ChatLoomDrawnGeneratedImages.element("wpPlay", icon, media.focus(icon.backingSize).offsetBy(dx: media.minX, dy: media.minY))) else { return nil }
        }
        let extras = chrome.extras
        guard extras.marks.isEmpty, extras.boxes.isEmpty, extras.media.isEmpty, extras.shimmer == nil, extras.typingDots == nil else { return nil }
        for element in extras.rich {
            guard drawnKinds.contains(element.custom ?? element.kind.rawValue), element.material == nil, element.animation == 0 else { return nil }
        }
        let textUse = chrome.families.intersection([.links, .entities, .richText])
        var parts: [Part] = []
        var links: [String: ChatLoomTextBubble.Link] = [:]
        for part in extras.parts {
            var ranges: [(range: NSRange, target: String)] = []
            if textUse.contains(.links) {
                let table = ChatLoomTextBubble.links(part.text.layout, prefix: "wp.\(part.suffix)")
                ranges = table.ranges
                links.merge(table.values) { current, _ in current }
            }
            guard let text = ChatLoomTextBubble.hostLayout(part.text.layout, drawingSize: part.text.drawingSize, paletteIdentity: 0,
                                                           families: textUse, links: ranges, fold: part.text.fold) else { return nil }
            parts.append(Part(text: text.withFixedColors(), origin: part.text.origin))
        }
        var under: [Value] = []
        var over: [Value] = []
        for element in extras.rich {
            let value = element.value(imageName: element.image.map(ChatLoomDrawnGeneratedImages.name), key: 0)
            if element.overlay {
                over.append(value)
            } else {
                under.append(value)
            }
        }
        return Prepared(size: size, parts: parts, under: under, over: over, anchors: extras.anchors, links: links)
    }

    static func open(_ anchor: String, layout: WPLayout) -> Bool {
        ChatLoomDrawnRichActions.webpage(anchor, layout: layout, morph: { nil })
    }
}

final class ChatLoomDrawnPreviewImages: LoomImageSource {
    static let shared = ChatLoomDrawnPreviewImages()

    private let pipeline: LoomImagePipeline = {
        let pipeline = LoomImagePipeline()
        ChatLoomDrawnWebpage.register(pipeline)
        return pipeline
    }()

    func handles(_ name: String) -> Bool {
        ChatLoomDrawnGeneratedImages.handles(name) || name.hasPrefix(ChatLoomDrawnWebpage.imagePrefix)
    }

    func appliesTransforms(_ name: String) -> Bool {
        name.hasPrefix(ChatLoomDrawnWebpage.imagePrefix) && pipeline.appliesTransforms(name)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard name.hasPrefix(ChatLoomDrawnWebpage.imagePrefix), pipeline.appliesTransforms(name) else {
            return loadImage(name, size: size, scale: scale, update: update)
        }
        return pipeline.loadImage(name, size: size, scale: scale, options: options, update: update)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        if ChatLoomDrawnGeneratedImages.handles(name) {
            update(ChatLoomDrawnGeneratedImages.image(name), false)
            return nil
        }
        guard name.hasPrefix(ChatLoomDrawnWebpage.imagePrefix) else { return nil }
        return pipeline.loadImage(name, size: size, scale: scale, update: update)
    }
}
