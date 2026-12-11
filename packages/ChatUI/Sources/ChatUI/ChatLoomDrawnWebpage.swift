import Cocoa
import ColorPalette
import InlineStickerLayer
import LoomCore
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramMediaUtils
import TelegramTheme
import TGUIKit
import InlineStickers

enum ChatLoomDrawnWebpage {
    static let imagePrefix = "chatwebpage:"
    static let actionHeight: CGFloat = 36
    static let buttonImageInset: CGFloat = 6
    static let durationRadius: CGFloat = 4
    static let durationInset: CGFloat = 10
    static let registryLimit = 1024

    enum Entry {
        case transform(signal: (CGFloat) -> Signal<ImageDataTransformation, NoError>, arguments: TransformImageArguments)
        case duration(TextNodeLayout, TextNode)
        case textNode(TextNodeLayout, TextNode)
        case custom((CGSize, CGFloat, @escaping (CGImage?, Bool) -> Void) -> (() -> Void)?)
    }

    private static let lock = NSLock()
    private static var entries: [String: Entry] = [:]
    private static var actionLayouts: [String: TextViewLayout] = [:]
    private static var ivIcons: [String: CGImage] = [:]
    private static let queue = Queue(name: "org.telegram.loom.webpage", qos: .userInitiated)

    static func register(_ pipeline: LoomImagePipeline) {
        pipeline.register(imagePrefix, baking: { name, size, scale, _, deliver in
            guard let entry = ChatLoomDrawnWebpage.entry(name) else {
                deliver(nil, true)
                return nil
            }
            switch entry {
            case let .duration(layout, node):
                let image = generateImage(size, scale: scale, rotatedContext: { size, ctx in
                    let bounds = CGRect(origin: .zero, size: size)
                    ctx.clear(bounds)
                    ctx.setFillColor(NSColor(0x000000, 0.8).cgColor)
                    ctx.round(size, ChatLoomDrawnWebpage.durationRadius)
                    ctx.fill(bounds)
                    node.draw(bounds.focus(layout.size), in: ctx, backingScaleFactor: scale, backgroundColor: .clear)
                })
                deliver(image, true)
                return nil
            case let .textNode(layout, node):
                let image = generateImage(size, scale: scale, rotatedContext: { size, ctx in
                    let bounds = CGRect(origin: .zero, size: size)
                    ctx.clear(bounds)
                    node.draw(CGRect(origin: .zero, size: layout.size), in: ctx, backingScaleFactor: scale, backgroundColor: .clear)
                })
                deliver(image, true)
                return nil
            case let .custom(load):
                return load(size, scale, deliver)
            case let .transform(signal, source):
                let arguments = TransformImageArguments(corners: source.corners, imageSize: source.imageSize, boundingSize: source.boundingSize,
                                                        intrinsicInsets: source.intrinsicInsets, resizeMode: source.resizeMode,
                                                        emptyColor: source.emptyColor, scale: scale)
                let queue = ChatLoomDrawnWebpage.queue
                let disposable = (signal(scale) |> deliverOn(queue)).start(next: { data in
                    let render = {
                        let image = data.execute(arguments, data.data)?.generateImage()
                        if image != nil || data.data.fullSizeComplete { deliver(image, data.data.fullSizeComplete) }
                    }
                    if let prepare = data.prepare {
                        prepare(arguments, data.data) { queue.async(render) }
                    } else {
                        render()
                    }
                })
                return { disposable.dispose() }
            }
        })
    }

    static func entry(_ name: String) -> Entry? {
        lock.lock()
        defer { lock.unlock() }
        return entries[name]
    }

    static func store(_ name: String, _ entry: Entry) -> String {
        lock.lock()
        defer { lock.unlock() }
        if entries.count >= registryLimit, entries[name] == nil { entries.removeAll(keepingCapacity: true) }
        entries[name] = entry
        return name
    }

    static func messageToken(_ message: Message) -> String {
        "\(message.id.peerId.toInt64())_\(message.id.namespace)_\(message.id.id)"
    }

    static func argumentsToken(_ arguments: TransformImageArguments) -> String {
        let c = arguments.corners
        return "\(arguments.imageSize.width)x\(arguments.imageSize.height)_\(arguments.boundingSize.width)x\(arguments.boundingSize.height)_\(c.topLeft.corner),\(c.topRight.corner),\(c.bottomLeft.corner),\(c.bottomRight.corner)_\(arguments.resizeMode)_\(String(describing: arguments.emptyColor))"
    }

    static func mediaToken(_ id: MediaId?) -> String? {
        id.map { "\($0.namespace)_\($0.id)" }
    }

    static func actionLayout(_ text: String, color: NSColor, maxWidth: CGFloat = .greatestFiniteMagnitude) -> TextViewLayout {
        let key = "\(text)|\(color.argb)|\(System.backingScale)|\(maxWidth)"
        lock.lock()
        let cached = actionLayouts[key]
        lock.unlock()
        if let cached { return cached }
        let layout = TextViewLayout(.initialize(string: text, color: color, font: .medium(.title)), maximumNumberOfLines: 1, truncationType: .end, alignment: .center)
        layout.measure(width: maxWidth)
        lock.lock()
        if actionLayouts.count >= 64 { actionLayouts.removeAll(keepingCapacity: true) }
        actionLayouts[key] = layout
        lock.unlock()
        return layout
    }

    static func ivIcon(_ color: NSColor) -> CGImage? {
        let key = "\(color.argb)|\(System.backingScale)"
        lock.lock()
        let cached = ivIcons[key]
        lock.unlock()
        if let cached { return cached }
        guard let image = NSImage(named: "Icon_ChatIV")?.precomposed(color) else { return nil }
        lock.lock()
        if ivIcons.count >= 16 { ivIcons.removeAll(keepingCapacity: true) }
        ivIcons[key] = image
        lock.unlock()
        return image
    }

    struct ActionGeometry: Equatable {
        let border: CGRect
        let text: CGPoint
        let icon: CGRect?
    }

    static func actionGeometry(width: CGFloat, textSize: NSSize, iconSize: NSSize?) -> ActionGeometry {
        let border = CGRect(x: 0, y: 0, width: width, height: .borderSize)
        guard let iconSize else {
            let blockWidth = min(textSize.width, width)
            return ActionGeometry(border: border, text: CGPoint(x: round((width - blockWidth) / 2), y: floor((actionHeight - textSize.height) / 2)), icon: nil)
        }
        let iconWidth = iconSize.width + buttonImageInset
        var blockWidth = min(width, textSize.width)
        if blockWidth == width {
            blockWidth -= iconWidth
        } else {
            blockWidth = (width - textSize.width) >= iconWidth ? textSize.width : width - iconWidth
        }
        let icon = CGRect(x: round((width - blockWidth - iconSize.width - buttonImageInset) / 2), y: round((actionHeight - iconSize.height) / 2),
                          width: iconSize.width, height: iconSize.height)
        let text = CGPoint(x: icon.maxX + buttonImageInset, y: round((actionHeight - textSize.height) / 2) - 1)
        return ActionGeometry(border: border, text: text, icon: icon)
    }

    static func imageOrigin(_ layout: WPLayout, size: NSSize) -> CGPoint {
        guard layout.textLayout?.cutout == nil else {
            return CGPoint(x: layout.contentRect.width - size.width, y: layout.imageInsets.top)
        }
        return CGPoint(x: 0, y: layout.textLayout.map { $0.layoutSize.height + layout.imageInsets.top } ?? 0)
    }

    static func auctionOrigin(_ layout: WPLayout) -> CGPoint {
        guard layout.textLayout?.cutout == nil else {
            return CGPoint(x: 0, y: layout.imageInsets.top)
        }
        return CGPoint(x: 0, y: layout.textLayout.map { $0.layoutSize.height + layout.imageInsets.top } ?? 0)
    }

    static func mediaY(_ layout: WPMediaLayout) -> CGFloat {
        var y = layout.isLeadingMedia ? layout.insets.top : layout.contentRect.height - layout.mediaSize.height - (layout.action_text != nil ? actionHeight : 0)
        if layout.uniqueGift != nil { y += ChatLoomDrawnWebpageMedia.giftNodeOffset }
        return y
    }

    static func textY(_ layout: WPLayout) -> CGFloat {
        guard layout.isLeadingMedia, let text = layout.textLayout else { return 0 }
        return layout.contentRect.height - (text.layoutSize.height + text.layoutInsets.height) - (layout.action_text != nil ? actionHeight : 0)
    }

    static func addAction(_ text: String, layout: WPLayout, container: CGRect, to chrome: inout ChatLoomDrawnChrome) -> Bool {
        let color = layout.presentation.activity.main
        let rect = CGRect(x: container.minX, y: container.minY + layout.contentRect.height - actionHeight + layout.imageInsets.top * 2,
                          width: layout.contentRect.width, height: actionHeight)
        guard ChatLoomDrawnChrome.valid(rect) else { return false }
        var textLayout = actionLayout(text, color: color)
        if layout.adAttribute != nil, textLayout.layoutSize.width > rect.width {
            textLayout = actionLayout(text, color: color, maxWidth: rect.width)
        }
        let icon = layout.hasInstantPage ? ivIcon(color) : nil
        if layout.hasInstantPage, icon == nil { return false }
        let geometry = actionGeometry(width: rect.width, textSize: textLayout.layoutSize, iconSize: icon?.backingSize)
        guard chrome.element(.rect("wpActionBorder", geometry.border.offsetBy(dx: rect.minX, dy: rect.minY), color: color.withAlphaComponent(0.1))),
              chrome.add("wpa", textLayout, at: CGPoint(x: rect.minX + geometry.text.x, y: rect.minY + geometry.text.y)) != nil else { return false }
        if let icon, let iconFrame = geometry.icon {
            guard chrome.element(ChatLoomDrawnGeneratedImages.element("wpActionIcon", icon, iconFrame.offsetBy(dx: rect.minX, dy: rect.minY))) else { return false }
        }
        chrome.anchor("webpage:action", rect)
        return true
    }

    static func addArticle(_ layout: WPArticleLayout, container: CGRect, token: String, to chrome: inout ChatLoomDrawnChrome) -> Bool {
        let content = layout.content
        if let group = layout.groupLayout {
            let origin = CGPoint(x: container.minX, y: container.minY + (layout.textLayout.map { $0.layoutSize.height + 6.0 } ?? 0))
            guard ChatLoomDrawnWebpageMedia.addGroup(layout, group: group, origin: origin, token: token, to: &chrome) else { return false }
        }
        if layout.isLoadingStory, let arguments = layout.imageArguments {
            let y = layout.textLayout?.cutout == nil ? (layout.textLayout?.layoutSize.height ?? 0) + layout.imageInsets.top : layout.imageInsets.top
            let x = layout.textLayout?.cutout == nil ? 0 : layout.contentRect.width - arguments.boundingSize.width
            let rect = CGRect(origin: CGPoint(x: x, y: y), size: arguments.boundingSize).offsetBy(dx: container.minX, dy: container.minY)
            guard ChatLoomDrawnChrome.valid(rect), chrome.element(ChatLoomDrawnWebpageMedia.shimmerElement("wpStoryShimmer", frame: rect)) else { return false }
        }
        var image = layout.groupLayout == nil ? content.image : nil
        if content.image == nil, layout.groupLayout == nil, let file = content.file, let dimension = layout.imageSize, let id = file.id {
            var representations: [TelegramMediaImageRepresentation] = []
            representations.append(contentsOf: file.previewRepresentations)
            representations.append(TelegramMediaImageRepresentation(dimensions: PixelDimensions(dimension), resource: file.resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false))
            image = TelegramMediaImage(imageId: id, representations: representations, immediateThumbnailData: file.immediateThumbnailData, reference: nil, partialReference: file.partialReference, flags: [])
        }

        if let image {
            guard let arguments = layout.imageArguments, let imageToken = mediaToken(image.imageId) else { return false }
            let size = arguments.boundingSize
            let rect = CGRect(origin: imageOrigin(layout, size: size), size: size).offsetBy(dx: container.minX, dy: container.minY)
            guard ChatLoomDrawnChrome.valid(rect) else { return false }
            let account = layout.context.account
            let signal: (CGFloat) -> Signal<ImageDataTransformation, NoError>
            let kind: String
            if layout.wallpaper != nil || layout.isTheme {
                let isPattern: Bool
                if let settings = layout.content.themeSettings, let wallpaper = settings.wallpaper {
                    switch wallpaper {
                    case let .file(file):
                        isPattern = file.isPattern
                    default:
                        isPattern = false
                    }
                } else {
                    isPattern = layout.isPatternWallpaper
                }
                let representations = image.representations
                let file = layout.content.file
                let webpage = layout.webPage
                signal = { scale in
                    chatWallpaper(account: account, representations: representations, file: file, webpage: webpage, mode: .thumbnail, isPattern: isPattern, autoFetchFullSize: true, scale: scale, isBlurred: false, synchronousLoad: false)
                }
                kind = "wall"
            } else {
                let reference = layout.parent.adAttribute != nil ? ImageMediaReference.message(message: MessageReference(layout.parent), media: image)
                    : ImageMediaReference.webPage(webPage: WebpageReference(layout.webPage), media: image)
                let small = layout.smallThumb
                signal = { scale in
                    chatWebpageSnippetPhoto(account: account, imageReference: reference, scale: scale, small: small)
                }
                kind = small ? "snip" : "full"
            }
            let name = store("\(imagePrefix)\(kind):\(token):\(imageToken):\(argumentsToken(arguments))", .transform(signal: signal, arguments: arguments))
            guard chrome.element(.source("wpImage", name, rect, mode: "stretch")) else { return false }
            if let duration = layout.duration {
                let badgeSize = NSMakeSize(duration.0.size.width + 10, duration.0.size.height + 6)
                let badge = CGRect(x: rect.maxX - badgeSize.width - durationInset, y: rect.maxY - badgeSize.height - durationInset,
                                   width: badgeSize.width, height: badgeSize.height)
                let badgeName = store("\(imagePrefix)dur:\(token):\(duration.0.size.width)x\(duration.0.size.height):\(content.duration ?? 0)", .duration(duration.0, duration.1))
                guard chrome.element(.source("wpDuration", badgeName, badge, mode: "stretch")) else { return false }
            }
            if let count = layout.mediaCount, layout.groupLayout == nil {
                guard ChatLoomDrawnWebpageMedia.addCount(count, image: rect, to: &chrome) else { return false }
            }
            guard addArticleStatus(layout, image: image, frame: rect, token: token, to: &chrome) else { return false }
            chrome.anchor("webpage:media", rect)
        } else if content.crossplatformPalette != nil, content.crossplatformWallpaper != nil, content.themeSettings != nil {
            guard let arguments = layout.imageArguments, let palette = content.crossplatformPalette, let wallpaper = content.crossplatformWallpaper else { return false }
            let size = arguments.boundingSize
            let rect = CGRect(origin: imageOrigin(layout, size: size), size: size).offsetBy(dx: container.minX, dy: container.minY)
            guard ChatLoomDrawnChrome.valid(rect) else { return false }
            let context = layout.context
            let signal: (CGFloat) -> Signal<ImageDataTransformation, NoError> = { scale in
                crossplatformPreview(accountContext: context, palette: palette, wallpaper: wallpaper, mode: .thumbnail, scale: scale)
            }
            let name = store("\(imagePrefix)theme:\(token):\(content.hash):\(argumentsToken(arguments))", .transform(signal: signal, arguments: arguments))
            guard chrome.element(.source("wpImage", name, rect, mode: "stretch")) else { return false }
            chrome.anchor("webpage:media", rect)
        } else if let wallpaper = layout.wallpaper {
            switch wallpaper.chatHistoryInAppLink {
            case let .wallpaper(_, _, preview):
                switch preview {
                case let .color(color):
                    guard let arguments = layout.imageArguments else { return false }
                    let size = arguments.boundingSize
                    let rect = CGRect(origin: imageOrigin(layout, size: size), size: size).offsetBy(dx: container.minX, dy: container.minY)
                    guard chrome.element(.rect("wpWallColor", rect, color: color, radius: .cornerRadius)) else { return false }
                    chrome.anchor("webpage:media", rect)
                case let .gradient(_, colors, settings):
                    guard let arguments = layout.imageArguments else { return false }
                    let size = arguments.boundingSize
                    let rect = CGRect(origin: CGPoint(x: layout.contentRect.width - size.width, y: 0), size: size).offsetBy(dx: container.minX, dy: container.minY)
                    guard ChatLoomDrawnChrome.valid(rect) else { return false }
                    if colors.count > 2 {
                        guard chrome.element(ChatLoomDrawnWebpageMedia.wallpaperElement("wpWallGradient", colors: colors, frame: rect)) else { return false }
                    } else {
                        guard chrome.element(.source("wpWallGradient", ChatLoomDrawnWebpageMedia.gradientName(colors, rotation: settings.rotation), rect, mode: "stretch")) else { return false }
                    }
                    chrome.anchor("webpage:media", rect)
                default:
                    break
                }
            default:
                break
            }
        }

        if layout.isStickerPreview, let imageSize = layout.imageSize {
            let rect = CGRect(origin: imageOrigin(layout, size: imageSize), size: imageSize).offsetBy(dx: container.minX, dy: container.minY)
            guard ChatLoomDrawnChrome.valid(rect),
                  addStickerPreview(layout, frame: rect, token: token, to: &chrome) else { return false }
        }

        if let auction = layout.auctionAttribute, let imageSize = layout.imageSize {
            let rect = CGRect(origin: auctionOrigin(layout), size: imageSize).offsetBy(dx: container.minX, dy: container.minY)
            guard ChatLoomDrawnChrome.valid(rect),
                  addAuction(layout, attribute: auction, frame: rect, token: token, to: &chrome) else { return false }
        }
        return true
    }

#if DEBUG || LOOM_BENCH
    static func corpusMedia(_ i: Int32, chat: PeerId) -> [Media] {
        func photo(_ id: Int64, _ width: Int32, _ height: Int32) -> TelegramMediaImage {
            let representation = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width, height), resource: LocalFileMediaResource(fileId: id), progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
            return TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: id), representations: [representation], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        }
        func webpage(_ content: TelegramMediaWebpageLoadedContent) -> TelegramMediaWebpage {
            TelegramMediaWebpage(webpageId: MediaId(namespace: Namespaces.Media.LocalWebpage, id: Int64(7_770_400) + Int64(i)), content: .Loaded(content))
        }
        let base = Int64(7_770_500) + Int64(i) * 10
        if ChatLoomDrawnRichCorpus.webpageVideo {
            let long = (0 ..< 6).map { "Line \($0) of a *long* description with https://youtu.be/loom\($0) and https://t.me/lab\($0) links." }.joined(separator: "\n")
            let duration: Double = i % 4 == 3 ? 2339 : 8760
            let size: Int64 = i % 4 == 3 ? 263_600_000 : 1_067_500_000
            let thumb = TelegramMediaImageRepresentation(dimensions: PixelDimensions(1280, 720), resource: LocalFileMediaResource(fileId: base + 6), progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
            let file = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: base + 4), partialReference: nil, resource: LocalFileMediaResource(fileId: base + 4), previewRepresentations: [thumb], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: size, attributes: [.Video(duration: duration, size: PixelDimensions(1280, 720), flags: [.supportsStreaming], preloadSize: nil, coverTime: nil, videoCodec: nil), .FileName(fileName: "video.mp4")], alternativeRepresentations: [])
            let image = photo(base + 1, 1280, 720)
            let text: String? = i % 4 == 3 ? "Short description." : long
            let withFile = i % 6 != 5
            return [webpage(TelegramMediaWebpageLoadedContent(url: "https://www.youtube.com/watch?v=loom\(i)", displayUrl: "youtube.com/watch?v=loom\(i)", hash: i, type: "video", websiteName: "YouTube", title: "Video \(i): a long talk", text: text, embedUrl: "https://www.youtube.com/embed/loom\(i)", embedType: "iframe", embedSize: PixelDimensions(1280, 720), duration: Int(duration), author: "Lab", isMediaLargeByDefault: true, imageIsVideoCover: false, image: image, file: withFile ? file : nil, story: nil, attributes: [], instantPage: nil))]
        }
        if ChatLoomDrawnRichCorpus.webpageRest, i % 12 >= 6 {
            func loaded(_ type: String, url: String, title: String, text: String?, image: TelegramMediaImage? = nil, story: TelegramMediaStory? = nil, attributes: [TelegramMediaWebpageAttribute] = [], page: InstantPage? = nil) -> [Media] {
                [webpage(TelegramMediaWebpageLoadedContent(url: url, displayUrl: url.replacingOccurrences(of: "https://", with: ""), hash: i, type: type, websiteName: "Telegram", title: title, text: text, embedUrl: nil, embedType: nil, embedSize: nil, duration: nil, author: nil, isMediaLargeByDefault: nil, imageIsVideoCover: false, image: image, file: nil, story: story, attributes: attributes, instantPage: page))]
            }
            let caption = InstantPageCaption(text: .empty, credit: .empty)
            let items: [InstantPageBlock] = [0, 1, 2].map { .image(id: MediaId(namespace: Namespaces.Media.LocalImage, id: base + 5 + Int64($0)), caption: caption, url: nil, webpageId: nil, spoiler: false) }
            switch i % 12 {
            case 6:
                return loaded("telegram_background", url: "https://t.me/bg/loom-\(i)", title: "Chat background", text: "A wallpaper link.", image: photo(base + 1, 1280, 720))
            case 7:
                let page = InstantPage(blocks: [.title(.plain("Collage \(i)")), .paragraph(.plain("Body")), .collage(items: items, caption: caption)], media: [:], isComplete: true, rtl: false, url: "https://telegra.ph/collage-\(i)", views: nil)
                return loaded("article", url: "https://telegra.ph/collage-\(i)", title: "Collage \(i)", text: "An instant view collage.", image: photo(base + 2, 800, 450), page: page)
            case 8:
                let page = InstantPage(blocks: [.title(.plain("Slideshow \(i)")), .paragraph(.plain("Body")), .slideshow(items: items, caption: caption)], media: [:], isComplete: true, rtl: false, url: "https://telegra.ph/slides-\(i)", views: nil)
                return loaded("article", url: "https://telegra.ph/slides-\(i)", title: "Slideshow \(i)", text: "An instant view slideshow.", image: photo(base + 2, 800, 450), page: page)
            case 9:
                return loaded("telegram_story", url: "https://t.me/telegram/s/\(i)", title: "Telegram", text: nil, story: TelegramMediaStory(storyId: StoryId(peerId: chat, id: i), isMention: false))
            case 10:
                return loaded("telegram_nft", url: "https://t.me/nft/pepe-\(i)", title: "Plush Pepe", text: "A collectible gift.", attributes: [.starGift(TelegramMediaWebpageStarGiftAttribute(gift: .unique(ChatLoomDrawnServiceLab.uniqueGift)))])
            default:
                return loaded("article", url: "https://example.com/withheld-\(i)", title: "Photo preview \(i)", text: "A preview whose photo lockdown withholds.", image: photo(base + 3, 1280, 720))
            }
        }
        if ProcessInfo.processInfo.environment["SCREENLAB_WEBPAGE_AUCTION"] == "1", i % 3 == 0 {
            let sticker = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: base + 8), partialReference: nil, resource: LocalFileMediaResource(fileId: base + 8), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "image/webp", size: 1_000, attributes: [.Sticker(displayText: "🎁", packReference: nil, maskData: nil), .ImageSize(size: PixelDimensions(512, 512))], alternativeRepresentations: [])
            let gift = StarGift.Gift(id: Int64(i + 1), title: "Auction \(i)", file: sticker, price: 100, convertStars: 50, availability: .init(remains: 10, total: 500, resale: 0, minResaleStars: nil), soldOut: nil, flags: [.isAuction], upgradeStars: nil, releasedBy: nil, perUserLimit: nil, lockedUntilDate: nil, auctionSlug: "lab-\(i)", auctionGiftsPerRound: nil, auctionStartDate: nil, upgradeVariantsCount: nil, background: nil)
            let attribute = TelegramMediaWebpageGiftAuctionAttribute(gift: .generic(gift), endDate: Int32(Date().timeIntervalSince1970) + 3600 + i)
            return [webpage(TelegramMediaWebpageLoadedContent(url: "https://t.me/auction/lab-\(i)", displayUrl: "t.me/auction/lab-\(i)", hash: i, type: "telegram_auction", websiteName: "Telegram", title: "Gift auction \(i)", text: "Bid on a limited gift.", embedUrl: nil, embedType: nil, embedSize: nil, duration: nil, author: nil, isMediaLargeByDefault: nil, imageIsVideoCover: false, image: nil, file: nil, story: nil, attributes: [.giftAuction(attribute)], instantPage: nil))]
        }
        switch i % 6 {
        case 0:
            return [webpage(TelegramMediaWebpageLoadedContent(url: "https://telegram.org/blog/loom-\(i)", displayUrl: "telegram.org/blog", hash: i, type: "article", websiteName: "Telegram", title: "Loom preview \(i)", text: "A text-only link preview drawn in Loom.", embedUrl: nil, embedType: nil, embedSize: nil, duration: nil, author: nil, isMediaLargeByDefault: nil, imageIsVideoCover: false, image: nil, file: nil, story: nil, attributes: [], instantPage: nil))]
        case 1:
            return [webpage(TelegramMediaWebpageLoadedContent(url: "https://example.com/thumb-\(i)", displayUrl: "example.com", hash: i, type: "article", websiteName: "Example", title: "Small thumbnail \(i)", text: "A preview with a small square thumbnail on the trailing side of the text.", embedUrl: nil, embedType: nil, embedSize: nil, duration: nil, author: nil, isMediaLargeByDefault: nil, imageIsVideoCover: false, image: photo(base, 160, 160), file: nil, story: nil, attributes: [], instantPage: nil))]
        case 2:
            return [webpage(TelegramMediaWebpageLoadedContent(url: "https://example.com/photo-\(i)", displayUrl: "example.com", hash: i, type: "photo", websiteName: "Example", title: "Large photo \(i)", text: nil, embedUrl: nil, embedType: nil, embedSize: nil, duration: nil, author: nil, isMediaLargeByDefault: true, imageIsVideoCover: false, image: photo(base + 1, 1280, 720), file: nil, story: nil, attributes: [], instantPage: nil))]
        case 3:
            let page = InstantPage(blocks: [.title(.plain("Instant view \(i)")), .paragraph(.plain("Body"))], media: [:], isComplete: true, rtl: false, url: "https://telegra.ph/loom-\(i)", views: nil)
            return [webpage(TelegramMediaWebpageLoadedContent(url: "https://telegra.ph/loom-\(i)", displayUrl: "telegra.ph", hash: i, type: "article", websiteName: "Telegraph", title: "Instant view \(i)", text: "An article with an instant view button.", embedUrl: nil, embedType: nil, embedSize: nil, duration: nil, author: nil, isMediaLargeByDefault: nil, imageIsVideoCover: false, image: photo(base + 2, 800, 450), file: nil, story: nil, attributes: [], instantPage: page))]
        case 5:
            let file = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: base + 4), partialReference: nil, resource: LocalFileMediaResource(fileId: base + 4), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/pdf", size: 120_000, attributes: [.FileName(fileName: "Loom \(i).pdf")], alternativeRepresentations: [])
            return [webpage(TelegramMediaWebpageLoadedContent(url: "https://example.com/loom-\(i).pdf", displayUrl: "example.com", hash: i, type: "document", websiteName: "Example", title: "Document \(i)", text: nil, embedUrl: nil, embedType: nil, embedSize: nil, duration: nil, author: nil, isMediaLargeByDefault: nil, imageIsVideoCover: false, image: nil, file: file, story: nil, attributes: [], instantPage: nil))]
        default:
            return [webpage(TelegramMediaWebpageLoadedContent(url: "https://t.me/telegram", displayUrl: "t.me/telegram", hash: i, type: "telegram_channel", websiteName: "Telegram", title: "Telegram News", text: "Official Telegram channel.", embedUrl: nil, embedType: nil, embedSize: nil, duration: nil, author: nil, isMediaLargeByDefault: nil, imageIsVideoCover: false, image: photo(base + 3, 160, 160), file: nil, story: nil, attributes: [], instantPage: nil))]
        }
    }
#endif
}

final class ChatLoomDrawnWebpageContainer: View {
    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }
}

protocol ChatLoomWebpageHost: AnyObject {
    var webpageLayout: WPLayout? { get }
}

extension ChatLoomDrawnWebpage {
    static var items: [String: WeakItem] = [:]
    private static let itemsLock = NSLock()

    final class WeakItem {
        weak var item: ChatLoomWebpageHost?
        init(_ item: ChatLoomWebpageHost) { self.item = item }
    }

    static func track(_ token: String, item: ChatLoomWebpageHost) {
        itemsLock.lock()
        if items.count >= registryLimit, items[token] == nil { items = items.filter { $0.value.item != nil } }
        items[token] = WeakItem(item)
        itemsLock.unlock()
    }

    static func trackedItem(_ token: String) -> ChatLoomWebpageHost? {
        itemsLock.lock()
        defer { itemsLock.unlock() }
        return items[token]?.item
    }

    static func eligible(_ layout: WPLayout) -> Bool {
        if let article = layout as? WPArticleLayout {
            if article.content.image == nil, article.content.file != nil, article.imageSize != nil, article.content.file?.id == nil, article.groupLayout == nil { return false }
            return true
        }
        if let media = layout as? WPMediaLayout {
            return ChatLoomDrawnWebpageMedia.kind(media) != nil
        }
        return false
    }

    static func add(_ layout: WPLayout, frame: CGRect, message: Message, host: ChatLoomWebpageHost, scale: CGFloat, drawsPattern: Bool = true, to chrome: inout ChatLoomDrawnChrome) -> Bool {
        guard ChatLoomDrawnChrome.valid(frame) else { return false }
        let activity = layout.presentation.activity
        guard let bar = ChatLoomReplyBar.image(colors: activity, size: NSMakeSize(3, frame.height), scale: scale) else { return false }
        guard chrome.element(.barBox("webpageBox", frame, color: activity.main.withAlphaComponent(0.1), radius: .cornerRadius, bar: bar,
                                     barFrame: CGRect(x: 0, y: 0, width: 3, height: frame.height))) else { return false }
        chrome.anchor("webpage", frame)
        let container = layout.contentRect.offsetBy(dx: frame.minX, dy: frame.minY)
        let token = messageToken(message)
        track(token, item: host)

        let textOrigin = CGPoint(x: 0, y: textY(layout))
        if let text = layout.textLayout {
            guard let textFrame = chrome.add("wpt", text, at: CGPoint(x: container.minX + textOrigin.x, y: container.minY + textOrigin.y)) else { return false }
            chrome.text(text, frame: textFrame)
        }

        if let article = layout as? WPArticleLayout {
            guard addArticle(article, container: container, token: token, to: &chrome) else { return false }
        } else if let media = layout as? WPMediaLayout {
            let rect = CGRect(origin: CGPoint(x: container.minX, y: container.minY + mediaY(media)), size: media.mediaSize)
            guard ChatLoomDrawnChrome.valid(rect) else { return false }
            if let gift = media.uniqueGift {
                let textFrame = CGRect(origin: textOrigin, size: layout.textLayout.map { NSMakeSize($0.layoutSize.width + $0.layoutInsets.width, $0.layoutSize.height + $0.layoutInsets.height) } ?? .zero)
                let giftLocal = ChatLoomDrawnWebpageMedia.giftFrame(contentRect: layout.contentRect, textFrame: textFrame)
                let giftRect = giftLocal.offsetBy(dx: container.minX, dy: container.minY)
                let name = ChatLoomDrawnChrome.valid(giftRect) ? ChatLoomDrawnWebpageMedia.giftName(gift, centerY: rect.midY - giftRect.minY, context: layout.context) : nil
                let still: String?
                if let file = media.media as? TelegramMediaFile, file.isChatStaticSticker, !file.isAnimatedSticker, !file.isVideoSticker, !file.isWebm {
                    still = staticSticker(file, id: "", frame: rect, account: media.context.account, small: false).name
                } else {
                    still = nil
                }
                guard chrome.element(ChatLoomDrawnWebpageMedia.giftElement(backdrop: name.map { ($0, giftRect) }, media: rect, token: token, still: still)) else { return false }
                chrome.anchor("webpage:media", name != nil ? giftRect.union(rect) : rect)
            } else {
                guard ChatLoomDrawnWebpageMedia.add(media, rect: rect, token: token, to: &chrome) else { return false }
            }
        }

        if drawsPattern, let pattern = layout.presentation.pattern, layout.content.type != "edited" {
            var start = CGPoint(x: layout.size.width, y: 0)
            if let article = layout as? WPArticleLayout, let arguments = article.imageArguments, !article.isFullImageSize {
                start.x -= arguments.boundingSize.width + 5
            }
            let elements = ChatLoomDrawnWebpageMedia.patternElements("wpPattern", fileId: pattern, start: CGPoint(x: frame.minX + start.x, y: frame.minY + start.y), color: activity.main, context: layout.context)
            for element in elements {
                guard chrome.element(element) else { return false }
            }
        }

        guard ChatLoomDrawnWebpageMedia.addWhatThis(layout, container: container, textOrigin: textOrigin, to: &chrome) else { return false }

        if let actionText = layout.action_text {
            guard addAction(actionText, layout: layout, container: container, to: &chrome) else { return false }
        }
        return true
    }

    static func mediaControl(argument: String, host message: ChatLoomWebpageHost, size: NSSize) -> LoomNativeControl? {
        let parts = argument.split(separator: ".", maxSplits: 1).map(String.init)
        guard parts.count == 2, message.webpageLayout != nil else { return nil }
        switch parts[0] {
        case "node":
            return ChatLoomDrawnWebpageControl(token: parts[1], item: message, size: size)
        case "sticker":
            guard let media = message.webpageLayout as? WPMediaLayout, let file = media.media as? TelegramMediaFile else { return nil }
            return ChatLoomDrawnInlineStickerControl(InlineStickerView(account: media.context.account, file: file, size: size, playPolicy: .loop))
        case "tile", "emoji", "prize":
            guard let article = message.webpageLayout as? WPArticleLayout,
                  let argument = parts[1].split(separator: "~").last, let value = Int64(argument) else { return nil }
            let file: TelegramMediaFile?
            if parts[0] == "tile", let index = Int(exactly: value), article.stickerFiles.indices.contains(index) {
                file = article.stickerFiles[index]
            } else if parts[0] == "prize" {
                file = article.auctionAttribute?.gift.generic?.file
            } else {
                file = nil
            }
            let context = article.context
            let view: InlineStickerView
            if let file {
                view = InlineStickerView(account: context.account, file: file, size: size, playPolicy: .loop)
            } else if parts[0] == "emoji" {
                view = InlineStickerView(account: context.account, inlinePacksContext: context.inlinePacksContext,
                                         emoji: .init(fileId: value, file: nil, emoji: "⭐️"), size: size, playPolicy: .loop)
            } else {
                return nil
            }
            return ChatLoomDrawnInlineStickerControl(view)
        default:
            return ChatLoomDrawnWebpageMedia.control(kind: parts[0], token: parts[1], item: message, size: size)
        }
    }
}

final class ChatLoomDrawnWebpageControl: LoomNativeControl {
    private let token: String
    private let container: View
    private weak var shown: WPLayout?
    private var node: ChatMediaContentView?

    init?(token: String, item: ChatLoomWebpageHost, size: NSSize) {
        guard let layout = item.webpageLayout else { return nil }
        self.token = token
        self.container = ChatLoomDrawnWebpageContainer(frame: NSRect(origin: .zero, size: size))
        guard apply(layout, size: size) else { return nil }
    }

    var view: NSView { container }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        guard let item = ChatLoomDrawnWebpage.trackedItem(token), let layout = item.webpageLayout else { return }
        let size = container.frame.size
        if layout !== shown {
            _ = apply(layout, size: size)
        } else {
            node?.frame = container.bounds
        }
    }

    private func apply(_ layout: WPLayout, size: NSSize) -> Bool {
        shown = layout
        guard let media = layout as? WPMediaLayout else { return false }
        let type = media.contentNode()
        let current: ChatMediaContentView
        if let node, node.isKind(of: type) {
            current = node
        } else {
            node?.removeFromSuperview()
            current = type.init(frame: NSRect(origin: .zero, size: media.mediaSize))
            node = current
            container.addSubview(current)
        }
        current.userInteractionEnabled = media.isMediaClickable && media.uniqueGift == nil
        current.update(with: media.media, size: media.mediaSize, context: media.context, parent: media.parent, loomHistory: media.historyModel, parameters: media.parameters, approximateSynchronousValue: media.approximateSynchronousValue)
        current.frame = NSRect(origin: .zero, size: media.mediaSize)
        return true
    }

    deinit {
        node?.willRemove()
    }
}

private final class ChatLoomDrawnInlineStickerControl: LoomNativeControl {
    let view: NSView

    init(_ sticker: InlineStickerView) {
        view = sticker
        sticker.isEventLess = true
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
}
