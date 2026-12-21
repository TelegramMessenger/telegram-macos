import ChatCore
import ChatDrawnRows
import LoomCore
import LoomUI
import Postbox
import SwiftSignalKit
import LoomAppKit; import Colors; import FoundationUtils
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramTheme
import TelegramUtils
import InputDataUI

extension ChatLoomDrawnWebpage {
    static func mediaY(_ layout: WPMediaLayout) -> CGFloat {
        var y = layout.isLeadingMedia ? layout.insets.top : layout.contentRect.height - layout.mediaSize.height - (layout.action_text != nil ? actionHeight : 0)
        if layout.uniqueGift != nil { y += ChatLoomDrawnWebpageMedia.giftNodeOffset }
        return y
    }

    static func addArticle(_ layout: WPArticleLayout, container: CGRect, token: String, to chrome: inout ChatLoomDrawnChrome) -> Bool {
        let content = layout.content
        if let group = layout.groupLayout {
            let origin = CGPoint(x: container.minX, y: container.minY + (layout.textLayout.map { $0.layoutSize.height + 6.0 } ?? 0))
            guard ChatLoomDrawnWebpageMedia.addGroup(layout, group: group, origin: origin, token: token, to: &chrome) else { return false }
        }
        if layout.isLoadingStory, let arguments = layout.imageArguments {
            let y = layout.textCutout == nil ? (layout.textLayout?.layoutSize.height ?? 0) + layout.imageInsets.top : layout.imageInsets.top
            let x = layout.textCutout == nil ? 0 : layout.contentRect.width - arguments.boundingSize.width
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
                let badgeSize = NSMakeSize(duration.size.width + 10, duration.size.height + 6)
                let badge = CGRect(x: rect.maxX - badgeSize.width - durationInset, y: rect.maxY - badgeSize.height - durationInset,
                                   width: badgeSize.width, height: badgeSize.height)
                let badgeName = store("\(imagePrefix)dur:\(token):\(duration.size.width)x\(duration.size.height):\(content.duration ?? 0)", .duration(duration))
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
                    guard chrome.element(ChatLoomDrawnWebpageMedia.wallpaperElement("wpWallGradient", colors: colors, frame: rect, rotation: settings.rotation)) else { return false }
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

    static func add(_ layout: WPLayout, frame: CGRect, message: Message, host: ChatLoomWebpageHost, scale _: CGFloat, drawsPattern: Bool = true, to chrome: inout ChatLoomDrawnChrome) -> Bool {
        guard ChatLoomDrawnChrome.valid(frame) else { return false }
        let activity = layout.presentation.activity
        guard let bar = ChatLoomReplyBar(colors: activity, frame: CGRect(x: 0, y: 0, width: 3, height: frame.height)) else { return false }
        guard chrome.element(.barBox("webpageBox", frame, color: activity.main.withAlphaComponent(0.1), radius: .cornerRadius, bar: bar)) else { return false }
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
                let textFrame = CGRect(origin: textOrigin, size: layout.textLayout?.layoutSize ?? .zero)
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

    static func stickerFile(argument: String, host: ChatLoomWebpageHost) -> ChatLoomDrawnFileStickerLayer.Source? {
        let parts = argument.split(separator: ".", maxSplits: 1).map(String.init)
        guard parts.count == 2, let layout = host.webpageLayout else { return nil }
        if parts[0] == "sticker" {
            guard let media = layout as? WPMediaLayout, let file = media.media as? TelegramMediaFile else { return nil }
            return (file, media.context)
        }
        guard let article = layout as? WPArticleLayout, let last = parts[1].split(separator: "~").last, let value = Int64(last) else { return nil }
        if parts[0] == "tile", let index = Int(exactly: value), article.stickerFiles.indices.contains(index) {
            return (article.stickerFiles[index], article.context)
        }
        if parts[0] == "gsticker", let group = article.groupLayout, let index = Int(exactly: value), index >= 0, index < group.count,
           let file = group.messages[index].media.first as? TelegramMediaFile {
            return (file, article.context)
        }
        if parts[0] == "prize", let file = article.auctionAttribute?.gift.generic?.file {
            return (file, article.context)
        }
        return nil
    }

    static func mediaControl(argument: String, host message: ChatLoomWebpageHost, size _: NSSize) -> LoomNativeControl? {
        let parts = argument.split(separator: ".", maxSplits: 1).map(String.init)
        guard parts.count == 2, message.webpageLayout != nil else { return nil }
        return ChatLoomDrawnWebpageMedia.control(kind: parts[0], item: message)
    }
}

extension ChatLoomDrawnWebpageMedia {
    static func isSpoiler(_ layout: WPMediaLayout) -> Bool {
        isSpoilered(layout.parent, context: layout.context) && layout.parameters?.isRevealed == false
    }

    static func kind(_ layout: WPMediaLayout) -> Kind? {
        if let image = layout.media as? TelegramMediaImage {
            return .photo(image)
        }
        guard let file = layout.media as? TelegramMediaFile else { return nil }
        let type = layout.contentKind
        if type == .file {
            guard let parameters = layout.parameters as? ChatFileLayoutParameters, parameters.name != nil else { return nil }
            return .document(file, parameters)
        }
        if type == .music {
            guard let parameters = layout.parameters as? ChatMediaMusicLayoutParameters else { return nil }
            return .music(file, parameters)
        }
        if type == .voice {
            guard let parameters = layout.parameters as? ChatMediaVoiceLayoutParameters, parameters.transcribeData == nil else { return nil }
            return .voice(file, parameters)
        }
        if file.isVideo || file.isAnimated, type != .sticker, isSpoiler(layout) || layout.parent.containsSecretMedia {
            return .hiddenVideo(file)
        }
        if file.isVideo || file.isAnimated, let parameters = layout.parameters, type != .sticker {
            return file.isInstantVideo ? .roundVideo(file, parameters) : .stillVideo(file, parameters)
        }
        if type == .sticker {
            if file.isChatStaticSticker, !file.isAnimatedSticker, !file.isVideoSticker, !file.isWebm {
                return .sticker(file)
            }
            return .liveSticker(file)
        }
        return nil
    }

    static func add(_ layout: WPMediaLayout, rect: CGRect, token: String, to chrome: inout ChatLoomDrawnChrome) -> Bool {
        guard let kind = kind(layout) else { return false }
        let account = layout.context.account
        switch kind {
        case let .photo(image):
            let arguments = photoArguments(image, size: rect.size, parameters: layout.parameters, positionFlags: nil, grouped: false)
            let spoiler = isSpoiler(layout)
            let sensitive = isSensitive(layout.parent, context: layout.context)
            let secret = layout.parent.containsSecretMedia
            let status = CGRect(x: rect.midX - 20, y: rect.midY - 20, width: 40, height: 40)
            let automatic = fetchesFullPhoto(image, parent: layout.parent, parameters: layout.parameters, hidden: secret || spoiler)
            guard addPhoto(image, parent: layout.parent, account: account, rect: rect, arguments: arguments, id: "wpPhoto", token: token,
                           secret: secret || spoiler, protected: layout.parameters?.isProtected == true, automatic: automatic, to: &chrome) else { return false }
            if spoiler {
                guard let name = hiddenPreviewName(image, parent: layout.parent, account: account, size: rect.size, corners: arguments.corners, token: token),
                      chrome.element(.source("wpInk", name, rect, mode: "stretch")),
                      addSpoiler(rect: rect, corners: arguments.corners, sensitive: sensitive, to: &chrome) else { return false }
                if !sensitive {
                    guard ChatLoomDrawnRichMediaStatus.addHidden(image, message: layout.parent, slot: "wp", frame: status, id: "wpHiddenStatus", secret: secret,
                                                                 approximate: layout.approximateSynchronousValue, to: &chrome) else { return false }
                }
            } else if secret {
                guard ChatLoomDrawnRichMediaStatus.addHidden(image, message: layout.parent, slot: "wp", frame: status, id: "wpHiddenStatus", secret: secret,
                                                             approximate: layout.approximateSynchronousValue, to: &chrome) else { return false }
            } else {
                guard addLivePhoto(image, rect: rect, arguments: arguments, id: "wpLive", media: "live.\(token)", to: &chrome) else { return false }
                guard ChatLoomDrawnRichMediaStatus.addPhoto(image, message: layout.parent, slot: "wp", frame: status, id: "wpPhotoStatus", to: &chrome) else { return false }
            }
        case let .hiddenVideo(file):
            let corners = LoomImageOptions.chatMedia(nil, bubble: layout.parameters?.bubbleCorners(), inner: .cornerRadius)
            guard addHiddenVideo(file, parent: layout.parent, context: layout.context, parameters: layout.parameters, rect: rect, corners: corners,
                                 spoiler: isSpoiler(layout), token: token, slot: "wp", ids: HiddenVideoIds(video: "wpVideo", ink: "wpInk", spoiler: "wpSpoiler", status: "wpHiddenStatus"),
                                 anchor: "webpage:spoiler", approximate: layout.approximateSynchronousValue, to: &chrome) else { return false }
        case let .stillVideo(file, parameters):
            chrome.anchor("webpage:media", rect)
            let opensInViewer = layout.isMediaClickable && layout.uniqueGift == nil
                && ChatLoomDrawnRichActions.opensWebpageVideo(file, parent: layout.parent)
            return addVideoStill(file, parameters: parameters, parent: previewParent(layout.parent), context: layout.context,
                                 rect: rect, position: nil, token: token, slot: "main", player: autoplays(parameters, parent: layout.parent) ? "video.\(token)" : nil,
                                 opensInViewer: opensInViewer, to: &chrome)
        case let .roundVideo(file, parameters):
            chrome.anchor("webpage:media", rect)
            return addRoundVideo(file, parameters: parameters, parent: previewParent(layout.parent), account: account, rect: rect, token: token,
                                 player: autoplays(parameters, parent: layout.parent) ? "round.\(token)" : nil, to: &chrome)
        case let .voice(file, parameters):
            guard addVoice(file, parameters: parameters, layout: layout, rect: rect, token: token, to: &chrome) else { return false }
        case let .document(file, parameters):
            guard addDocument(file, parameters: parameters, layout: layout, rect: rect, token: token, to: &chrome) else { return false }
        case let .music(file, parameters):
            guard addMusic(file, parameters: parameters, parent: layout.parent, account: account, rect: rect,
                           token: token, slot: "wp", id: "wpMusic", to: &chrome) else { return false }
        case let .sticker(file):
            guard chrome.element(ChatLoomDrawnWebpage.staticSticker(file, id: "wpStillSticker", frame: rect, account: account, small: false)) else { return false }
        case .liveSticker:
            guard chrome.element(.media("wpLiveSticker", kind: "wp", argument: "sticker.\(token)", rect)) else { return false }
        }
        chrome.anchor("webpage:media", rect)
        return true
    }

    struct HiddenVideoIds {
        let video: String
        let ink: String
        let spoiler: String
        let status: String
    }

    static func isGroupSticker(_ file: TelegramMediaFile) -> Bool {
        file.isAnimatedSticker || file.isVideoSticker || file.isStaticSticker || (file.isSticker && file.mimeType == "image/webp")
    }

    static func drawsGroupVideo(_ file: TelegramMediaFile, kind: ChatMediaContentKind) -> Bool {
        (file.isVideo || file.isAnimated) && (kind == .interactive || kind == .instantVideo)
    }

    static func autoplays(_ parameters: ChatMediaLayoutParameters, parent: Message) -> Bool {
        guard parameters.autoplay else { return false }
        if let timeout = parent.autoremoveAttribute?.timeout, timeout <= 60 { return false }
        return true
    }

    static func addHiddenVideo(_ file: TelegramMediaFile, parent: Message, context: any AccountContextProtocol, parameters: ChatMediaLayoutParameters?,
                               rect: CGRect, corners: LoomImageOptions, spoiler: Bool, token: String, slot: String, ids: HiddenVideoIds,
                               anchor: String, approximate: Bool, to chrome: inout ChatLoomDrawnChrome) -> Bool {
        let account = context.account
        let image = TelegramMediaImage(imageId: file.fileId, representations: file.previewRepresentations, immediateThumbnailData: file.immediateThumbnailData, reference: nil, partialReference: nil, flags: TelegramMediaImageFlags())
        let sensitive = isSensitive(parent, context: context)
        let fileReference = FileMediaReference.message(message: MessageReference(parent), media: file)
        guard let fileToken = ChatLoomDrawnWebpage.mediaToken(file.id) else { return false }
        let dimensions = file.dimensions?.size ?? rect.size
        let blur = parameters?.fillContent != true
        let arguments = TransformImageArguments(corners: corners, imageSize: blur ? dimensions.aspectFitted(rect.size) : dimensions.aspectFilled(rect.size), boundingSize: rect.size, resizeMode: blur ? .blurBackground : .none)
        let videoName = ChatLoomDrawnWebpage.store("\(ChatLoomDrawnWebpage.imagePrefix)svideo:\(token):\(fileToken):\(ChatLoomDrawnWebpage.argumentsToken(arguments))", .transform(signal: { scale in
            chatSecretMessageVideo(account: account, fileReference: fileReference, scale: scale)
        }, arguments: arguments))
        guard chrome.element(.source(ids.video, videoName, rect, mode: "stretch")) else { return false }
        if spoiler {
            guard let name = hiddenPreviewName(image, parent: parent, account: account, size: rect.size, corners: corners, token: token),
                  chrome.element(.source(ids.ink, name, rect, mode: "stretch")),
                  addSpoiler(rect: rect, corners: corners, sensitive: sensitive, id: ids.spoiler, anchor: anchor, to: &chrome) else { return false }
        }
        if !(spoiler && sensitive) {
            let status = CGRect(x: rect.midX - 20, y: rect.midY - 20, width: 40, height: 40)
            guard ChatLoomDrawnRichMediaStatus.addHidden(file, message: parent, slot: slot, frame: status, id: ids.status, secret: parent.containsSecretMedia,
                                                         approximate: approximate, to: &chrome) else { return false }
        }
        return true
    }

    static func addRoundVideo(_ file: TelegramMediaFile, parameters: ChatMediaLayoutParameters, parent: Message, account: Account, rect: CGRect,
                              token: String, player: String?, to chrome: inout ChatLoomDrawnChrome) -> Bool {
        guard let fileToken = ChatLoomDrawnWebpage.mediaToken(file.id) else { return false }
        let side = min(rect.width, rect.height)
        let frame = CGRect(x: rect.minX + floor((rect.width - side) / 2), y: rect.minY + floor((rect.height - side) / 2), width: side, height: side)
        let size = frame.size
        let dimensions = file.dimensions?.size ?? size
        let arguments = TransformImageArguments(corners: LoomImageOptions(radius: side / 2), imageSize: dimensions.aspectFilled(size), boundingSize: size, resizeMode: .none)
        let reference = FileMediaReference.message(message: MessageReference(parent), media: file)
        let name = ChatLoomDrawnWebpage.store("\(ChatLoomDrawnWebpage.imagePrefix)round:\(token):\(fileToken):\(ChatLoomDrawnWebpage.argumentsToken(arguments))", .transform(signal: { scale in
            chatMessageVideo(account: account, fileReference: reference, scale: scale)
        }, arguments: arguments))
        var still = ChatLoomDrawnElement.source("wpRound", name, frame, mode: "stretch")
        if parameters.isProtected { still.extra["pc"] = .bool(true) }
        guard chrome.element(still) else { return false }
        if let player {
            guard chrome.element(.media("wpRound.player", kind: "wp", argument: player, frame)) else { return false }
        }
        return true
    }

    static func addDocument(_ file: TelegramMediaFile, parameters: ChatFileLayoutParameters, layout: WPMediaLayout, rect: CGRect, token: String, to chrome: inout ChatLoomDrawnChrome) -> Bool {
        addDocument(file, parameters: parameters, parent: layout.parent, context: layout.context, approximate: layout.approximateSynchronousValue,
                    rect: rect, token: token, slot: "wp", id: "wp", model: true, to: &chrome)
    }

    static func addDocument(_ file: TelegramMediaFile, parameters: ChatFileLayoutParameters, parent: Message, context: any AccountContextProtocol, approximate: Bool,
                            rect: CGRect, token: String, slot: String, id: String, model hostsModel: Bool, to chrome: inout ChatLoomDrawnChrome) -> Bool {
        guard let name = parameters.name else { return false }
        let hasThumb = !file.previewRepresentations.isEmpty
        let leftInset: CGFloat = hasThumb ? 80 : 50
        let top = hostsModel ? modelTop(parameters, file: file, height: rect.height) : 0
        let center = top + floorToScreenPixels(System.backingScale, (rect.height - top) / 2)
        if top > 0 {
            let model = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: max(0, top - ChatFileLayoutParameters.modelPreviewSpacing))
            guard ChatLoomDrawnChrome.valid(model), chrome.element(.media(id + "Model", kind: "wp", argument: "model.\(token)", model)) else { return false }
            chrome.anchor("webpage:model", model)
        }
        if hasThumb {
            let thumb = CGRect(x: rect.minX, y: rect.minY + top, width: 70, height: 70)
            let arguments = TransformImageArguments(corners: LoomImageOptions(radius: 8), imageSize: file.previewRepresentations[0].dimensions.size, boundingSize: NSMakeSize(70, 70))
            let account = context.account
            let reference = FileMediaReference.message(message: MessageReference(parent), media: file)
            guard let fileToken = ChatLoomDrawnWebpage.mediaToken(file.id) else { return false }
            let thumbName = ChatLoomDrawnWebpage.store("\(ChatLoomDrawnWebpage.imagePrefix)fthumb:\(token):\(fileToken):\(ChatLoomDrawnWebpage.argumentsToken(arguments))", .transform(signal: { scale in
                chatMessageImageFile(account: account, fileReference: reference, progressive: false, scale: scale, synchronousLoad: false)
            }, arguments: arguments))
            guard chrome.element(.source(id + "FileThumb", thumbName, thumb, mode: "stretch")) else { return false }
        }
        let nameFrame = CGRect(x: rect.minX + leftInset, y: rect.minY + (hasThumb ? center - name.size.height - 2 : top + 1), width: name.size.width, height: name.size.height)
        guard ChatLoomDrawnChrome.valid(nameFrame),
              chrome.element(.source(id + "FileName", textNodeName(name, token: "fname:\(token)"), nameFrame, mode: "stretch")) else { return false }
        return ChatLoomDrawnRichMediaStatus.addFile(file, parameters: parameters, message: parent, slot: slot, rect: rect, top: top, id: id + "File",
                                                    approximate: approximate, to: &chrome)
    }

    static func addGroup(_ layout: WPArticleLayout, group: GroupedLayout, origin: CGPoint, token: String, to chrome: inout ChatLoomDrawnChrome) -> Bool {
        let account = layout.context.account
        guard layout.parameters.count == group.count else { return false }
        for index in 0 ..< group.count {
            let frame = group.frame(at: index).offsetBy(dx: origin.x, dy: origin.y)
            guard ChatLoomDrawnChrome.valid(frame), let media = group.messages[index].media.first else { return false }
            let parameters = layout.parameters[index]
            let parent = layout.parent.withUpdatedGroupingKey(group.messages[index].groupingKey)
            let spoiler = (parameters.forceSpoiler || isSpoilered(parent, context: layout.context)) && !parameters.isRevealed
            let secret = parent.containsSecretMedia
            let restricted = secret || spoiler
            if let image = media as? TelegramMediaImage {
                let arguments = photoArguments(image, size: frame.size, parameters: parameters, positionFlags: group.position(at: index), grouped: true)
                let automatic = !restricted && image.video != nil && !LockdownContentPolicy.restrictsAutomaticMedia && parameters.automaticDownloadFunc(parent)
                guard addPhoto(image, parent: parent, account: account, rect: frame, arguments: arguments, id: "wpGroup\(index)", token: token,
                               secret: restricted, protected: parameters.isProtected, automatic: automatic, to: &chrome) else { return false }
                let status = CGRect(x: frame.midX - 15, y: frame.midY - 15, width: 30, height: 30)
                if !spoiler { chrome.anchor("webpage:media:\(index)", frame) }
                if restricted {
                    let sensitive = spoiler && isSensitive(parent, context: layout.context)
                    if spoiler {
                        guard let name = hiddenPreviewName(image, parent: parent, account: account, size: frame.size, corners: arguments.corners, token: token),
                              chrome.element(.source("wpGroupInk\(index)", name, frame, mode: "stretch")),
                              addSpoiler(rect: frame, corners: arguments.corners, sensitive: sensitive, id: "wpGroupSpoiler\(index)",
                                         anchor: "webpage:media:\(index)", to: &chrome) else { return false }
                    }
                    if !sensitive {
                        guard ChatLoomDrawnRichMediaStatus.addHidden(image, message: parent, slot: "g\(index)", frame: status, id: "wpGroupStatus\(index)", secret: secret,
                                                                     approximate: layout.approximateSynchronousValue, to: &chrome) else { return false }
                        if !spoiler { chrome.anchor("webpage:transfer:\(index)", status) }
                    }
                } else {
                    guard addLivePhoto(image, rect: frame, arguments: arguments, id: "wpGroupLive\(index)", media: "glive.\(token)~\(index)", to: &chrome),
                          ChatLoomDrawnRichMediaStatus.addPhoto(image, message: parent, slot: "g\(index)", frame: status, id: "wpGroupStatus\(index)", to: &chrome) else { return false }
                    chrome.anchor("webpage:transfer:\(index)", status)
                }
                continue
            } else if let file = media as? TelegramMediaFile, !restricted, file.isChatStaticSticker,
                      !file.isAnimatedSticker, !file.isVideoSticker, !file.isWebm {
                var sticker = ChatLoomDrawnWebpage.staticSticker(file, id: "wpGroup\(index)", frame: frame, account: account, small: false)
                if parameters.isProtected { sticker.extra["pc"] = .bool(true) }
                guard chrome.element(sticker) else { return false }
            } else if let file = media as? TelegramMediaFile, Self.drawsGroupVideo(file, kind: group.contentKind(for: index)) {
                if restricted {
                    let corners = LoomImageOptions.chatMedia(group.position(at: index), bubble: parameters.bubbleCorners(), inner: .cornerRadius)
                    let ids = HiddenVideoIds(video: "wpGroupVideo\(index)", ink: "wpGroupInk\(index)", spoiler: "wpGroupSpoiler\(index)", status: "wpGroupStatus\(index)")
                    if !spoiler { chrome.anchor("webpage:media:\(index)", frame) }
                    guard addHiddenVideo(file, parent: parent, context: layout.context, parameters: parameters, rect: frame, corners: corners, spoiler: spoiler,
                                         token: "\(token)~\(index)", slot: "g\(index)", ids: ids, anchor: "webpage:media:\(index)",
                                         approximate: layout.approximateSynchronousValue, to: &chrome) else { return false }
                    continue
                }
                chrome.anchor("webpage:media:\(index)", frame)
                guard addVideoStill(file, parameters: parameters, parent: previewParent(parent), context: layout.context,
                                    rect: frame, position: group.position(at: index), token: token, slot: "\(index)",
                                    player: autoplays(parameters, parent: parent) ? "gvideo.\(token)~\(index)" : nil, to: &chrome) else { return false }
                continue
            } else if let file = media as? TelegramMediaFile, !restricted, !Self.isGroupSticker(file) {
                _ = parameters.makeLabelsForWidth(frame.width)
                let slot = "g\(index)"
                let itemToken = "\(token)~\(index)"
                if let music = parameters as? ChatMediaMusicLayoutParameters {
                    guard addMusic(file, parameters: music, parent: parent, account: account, rect: frame, token: itemToken, slot: slot,
                                   id: "wpGroupMusic\(index)", to: &chrome) else { return false }
                } else if let voice = parameters as? ChatMediaVoiceLayoutParameters {
                    guard ChatLoomDrawnRichMediaStatus.addVoice(file, parameters: voice, message: parent, slot: slot, rect: frame,
                                                                id: "wpGroupVoice\(index)", to: &chrome) else { return false }
                } else if let document = parameters as? ChatFileLayoutParameters {
                    guard addDocument(file, parameters: document, parent: parent, context: layout.context, approximate: layout.approximateSynchronousValue,
                                      rect: frame, token: itemToken, slot: slot, id: "wpGroup\(index)", model: false, to: &chrome) else { return false }
                } else {
                    return false
                }
            } else if let file = media as? TelegramMediaFile, Self.isGroupSticker(file) {
                guard chrome.element(.media("wpGroupSticker\(index)", kind: "wp", argument: "gsticker.\(token)~\(index)", frame)) else { return false }
            } else {
                return false
            }
            chrome.anchor("webpage:media:\(index)", frame)
        }
        return true
    }

    static func control(kind: String, item: ChatLoomWebpageHost) -> LoomNativeControl? {
        switch kind {
        case "model":
            guard let layout = item.webpageLayout as? WPMediaLayout, let file = layout.media as? TelegramMediaFile else { return nil }
            return ChatLoomDrawnRichMediaStatus.modelControl(file: file, message: layout.parent, parameters: layout.parameters, context: layout.context)
        default:
            return nil
        }
    }
}

extension ChatLoomDrawnRichActions {
    static func webMedia(_ layout: WPMediaLayout, morph: (() -> ModalMorphRegion?)?) -> Bool {
        guard layout.isMediaClickable, layout.uniqueGift == nil else {
            layout.invokeAction(morphRegion: morph)
            return true
        }
        if case let .stillVideo(file, parameters)? = ChatLoomDrawnWebpageMedia.kind(layout),
           opensWebpageVideo(file, parent: layout.parent) {
            show(file, parent: layout.parent, parameters: parameters)
            return true
        }
        return node(layout.media, parent: layout.parent, parameters: layout.parameters, context: layout.context)
    }

    static func article(_ layout: WPArticleLayout) -> Bool {
        if let image = layout.content.image, let representation = image.representationForDisplayAtSize(PixelDimensions(1280, 1280)) {
            var status: MediaResourceStatus?
            layout.context.account.postbox.mediaBox.resourceStatus(representation.resource, approximateSynchronousValue: true).start(next: { value in
                if status == nil { status = value }
            }).dispose()
            switch status {
            case .Remote?:
                let reference = layout.parent.adAttribute != nil
                    ? ImageMediaReference.message(message: MessageReference(layout.parent), media: image)
                    : ImageMediaReference.webPage(webPage: WebpageReference(layout.webPage), media: image)
                store("article/\(layout.parent.id)/\(image.imageId.id)", chatMessagePhotoInteractiveFetched(account: layout.context.account, imageReference: reference).start())
                return true
            case .Fetching?, .Paused?:
                chatMessagePhotoCancelInteractiveFetch(account: layout.context.account, photo: image)
                cancelStoredFetch("article/\(layout.parent.id)/\(image.imageId.id)")
                return true
            default:
                break
            }
        }
        openArticle(layout)
        return true
    }

    static func openArticle(_ layout: WPArticleLayout) {
        if layout.isLoadingStory { return }
        if layout.hasInstantPage {
            layout.chatInteraction.reportFeedEvent?(layout.parent.id, .openInstantView)
            ChatNavigationHooks.shared.openBrowserTab(layout.context, .instantView(url: layout.content.url, webPage: layout.parent.media[0] as! TelegramMediaWebpage, anchor: extractAnchor(from: layout.parent.text, matching: layout.content.url)))
            return
        }
        if layout.isGalleryAssemble {
            showChatGallery(context: layout.context, message: layout.parent, layout.historyModel, type: .alone, chatMode: layout.chatInteraction.mode, chatLocation: layout.chatInteraction.chatLocation, cachedPeerData: layout.chatInteraction.presentation.cachedData, analyticsContext: layout.chatInteraction.captureAnalyticsContext())
        } else if layout.isStory {
            layout.openStory()
        } else if let wallpaper = layout.wallpaper {
            ChatHistoryLink.execute(inapp: wallpaper)
        } else if let link = layout.themeLink {
            ChatHistoryLink.execute(inapp: link)
        } else if !layout.content.url.isEmpty {
            let safe = layout.parent.webpagePreviewAttribute?.isSafe == true
            layout.chatInteraction.processMessageLink(ChatHistoryLink.external(link: layout.content.url, !safe), messageId: layout.parent.id)
        }
    }

    static func webpage(_ anchor: String, layout: WPLayout?, morph: (() -> ModalMorphRegion?)?) -> Bool {
        guard let layout else { return false }
        switch anchor {
        case "webpage", "webpage:action":
            layout.invokeAction(morphRegion: morph)
            return true
        case "webpage:whatThis":
            ChatHistoryUIHooks.shared.showFragmentAdsInfo(layout.context, layout.parent, layout.chatInteraction, morph.map { .region($0) } ?? .automatic)
            return true
        case "webpage:adHide":
            layout.premiumBoarding()
            return true
        case "webpage:spoiler":
            guard let layout = layout as? WPMediaLayout else { return false }
            return reveal(layout.parameters, parent: layout.parent)
        case "webpage:model":
            guard let layout = layout as? WPMediaLayout, let file = layout.media as? TelegramMediaFile else { return false }
            open(file, parent: layout.parent, parameters: layout.parameters, context: layout.context)
            return true
        case "webpage:media":
            if let layout = layout as? WPMediaLayout {
                return webMedia(layout, morph: morph)
            }
            if let layout = layout as? WPArticleLayout {
                return article(layout)
            }
            return false
        default:
            let transfer = anchor.hasPrefix("webpage:transfer:")
            let videoTransfer = anchor.hasPrefix("webpage:videoTransfer:")
            let slot = anchor.split(separator: ":").last
            if videoTransfer, slot == "main", let layout = layout as? WPMediaLayout, let file = layout.media as? TelegramMediaFile {
                if !layout.isMediaClickable || layout.uniqueGift != nil {
                    return webMedia(layout, morph: morph)
                }
                return self.videoTransfer(file, parent: layout.parent, parameters: layout.parameters, context: layout.context)
            }
            guard transfer || videoTransfer || anchor.hasPrefix("webpage:media:"),
                  let index = slot.flatMap({ Int($0) }),
                  let layout = layout as? WPArticleLayout, let group = layout.groupLayout,
                  index >= 0, index < group.messages.count, index < layout.parameters.count,
                  let media = group.messages[index].media.first else { return false }
            let parent = layout.parent.withUpdatedGroupingKey(group.messages[index].groupingKey)
            if videoTransfer, let file = media as? TelegramMediaFile {
                return self.videoTransfer(file, parent: parent, parameters: layout.parameters[index], context: layout.context)
            }
            if transfer, let image = media as? TelegramMediaImage {
                switch status(image, parent: parent, context: layout.context) {
                case .Fetching?, .Paused?:
                    cancel(image, parent: parent, parameters: nil, context: layout.context)
                    return true
                default:
                    break
                }
            }
            return node(media, parent: parent, parameters: layout.parameters[index], context: layout.context)
        }
    }
}
