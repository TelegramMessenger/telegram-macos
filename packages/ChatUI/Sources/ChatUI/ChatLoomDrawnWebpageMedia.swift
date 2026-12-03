import Cocoa
import ArchiveUtils
import AudioPlayerCore
import ColorPalette
import FoundationUtils
import Localization
import LoomCore
import LoomUI
import MessageUtils
import Postbox
import SwiftSignalKit
import TelegramContext
import InlineStickers
import TelegramCore
import TelegramMedia
import TelegramMediaResources
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils
import TGUIKit
import UniqueGiftBackground

enum ChatLoomDrawnWebpageMedia {
    struct Placement {
        let position: CGPoint
        let size: CGFloat

        init(_ position: CGPoint, _ size: CGFloat) {
            self.position = position
            self.size = size
        }
    }

    static let placements: [Placement] = [
        Placement(CGPoint(x: 176.0, y: 13.0), 38.0),
        Placement(CGPoint(x: 51.0, y: 45.0), 58.0),
        Placement(CGPoint(x: 349.0, y: 36.0), 58.0),
        Placement(CGPoint(x: 132.0, y: 64.0), 46.0),
        Placement(CGPoint(x: 241.0, y: 64.0), 54.0),
        Placement(CGPoint(x: 68.0, y: 121.0), 44.0),
        Placement(CGPoint(x: 178.0, y: 122.0), 47.0),
        Placement(CGPoint(x: 315.0, y: 122.0), 47.0),
    ]

    static let patternRenderSize = NSMakeSize(64, 64)
    static let shimmerBase = NSColor(rgb: 0x748391, alpha: 0.2)
    static let shimmerShine = NSColor(rgb: 0x748391, alpha: 0.35)
    static let adSettingsWidth: CGFloat = 30
    static let giftCornerRadius: CGFloat = 10
    static let giftNodeOffset: CGFloat = -28

    private static var whatThisLayouts: [String: TextViewLayout] = [:]
    private static var icons: [String: CGImage] = [:]
    private static var giftSources: [ObjectIdentifier: UniqueGiftLoomImages] = [:]

    static func patternFrame(_ placement: Placement, start: CGPoint) -> CGRect {
        let itemSize = CGSize(width: placement.size / 3.0, height: placement.size / 3.0)
        return CGRect(origin: CGPoint(x: start.x - placement.position.x / 3.0 - itemSize.width * 0.5, y: start.y + placement.position.y / 3.0 - itemSize.height * 0.5), size: itemSize)
    }

    static func patternAlpha(_ placement: Placement) -> CGFloat {
        let fraction = min(1.0, max(0.0, abs(placement.position.x) / 400.0))
        return CGFloat(Float(0.3) * Float(1.0 - fraction))
    }

    static func patternElements(_ id: String, fileId: Int64, start: CGPoint, color: NSColor, context: any AccountContextProtocol) -> [ChatLoomDrawnElement] {
        let name = patternName(fileId: fileId, color: color, context: context)
        return placements.enumerated().map { index, placement in
            var element = ChatLoomDrawnElement.source("\(id)\(index)", name, patternFrame(placement, start: start), mode: "stretch")
            element.alpha = patternAlpha(placement)
            element.overlay = true
            return element
        }
    }

    static func isDefaultStatusPack(_ reference: StickerPackReference?) -> Bool {
        if case let .id(id, _) = reference, id == 773947703670341676 || id == 2964141614563343 {
            return true
        }
        return reference == .iconStatusEmoji
    }

    static func patternName(fileId: Int64, color: NSColor, context: any AccountContextProtocol) -> String {
        let name = "\(ChatLoomDrawnWebpage.imagePrefix)emoji:\(fileId):\(color.argb)"
        if ChatLoomDrawnWebpage.entry(name) != nil { return name }
        let account = context.account
        let files = context.inlinePacksContext.load(fileId: fileId)
        return ChatLoomDrawnWebpage.store(name, .custom({ _, scale, deliver in
            let size = ChatLoomDrawnWebpageMedia.patternRenderSize
            let signal = files |> filter { $0 != nil } |> take(1) |> mapToSignal { file -> Signal<CGImage?, NoError> in
                guard let file else { return .single(nil) }
                return ChatLoomDrawnWebpageMedia.emojiImage(file, account: account, size: size, scale: scale, textColor: color)
                    |> map { image in image.flatMap { ChatLoomDrawnWebpageMedia.multiply($0, color) } }
            }
            let disposable = signal.start(next: { image in deliver(image, true) })
            return { disposable.dispose() }
        }))
    }

    static func emojiImage(_ file: TelegramMediaFile, account: Account, size: NSSize, scale: CGFloat, textColor: NSColor, tint: NSColor? = nil) -> Signal<CGImage?, NoError> {
        let aspectSize = file.dimensions?.size.aspectFitted(size) ?? size
        let reference: FileMediaReference
        if let pack = file.stickerReference ?? file.emojiReference {
            reference = .stickerPack(stickerPack: pack, media: file)
        } else {
            reference = .standalone(media: file)
        }
        var fill: NSColor?
        if isDefaultStatusPack(file.emojiReference) { fill = theme.colors.accent }
        if file.paintToText { fill = textColor }
        if let tint { fill = tint }
        let arguments = TransformImageArguments(corners: ImageCorners(), imageSize: aspectSize, boundingSize: size, intrinsicInsets: NSEdgeInsets(), emptyColor: fill.map { .fill($0) }, scale: scale)
        let data: Signal<ImageDataTransformation, NoError>
        if file.mimeType == "image/webp" {
            data = chatMessageSticker(postbox: account.postbox, file: reference, small: aspectSize.width <= 5, scale: scale, fetched: true)
        } else {
            data = chatMessageAnimatedSticker(postbox: account.postbox, file: reference, small: aspectSize.width <= 5, scale: scale, size: aspectSize, fetched: true, thumbAtFrame: 0, isVideo: file.fileName == "webm-preview" || file.isVideoSticker)
        }
        return data |> map { transformation in
            let context = transformation.execute(arguments, transformation.data)
            context?.isContent = true
            return context?.generateDisplayImage()
        }
    }

    static func multiply(_ image: CGImage, _ color: NSColor) -> CGImage? {
        guard let rgb = color.usingColorSpace(.sRGB) else { return image }
        let width = image.width
        let height = image.height
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let data = context.data else { return nil }
        let pixels = data.bindMemory(to: UInt8.self, capacity: width * height * 4)
        let factors = [rgb.redComponent, rgb.greenComponent, rgb.blueComponent, rgb.alphaComponent].map { Float(max(0, min(1, $0))) }
        for index in 0 ..< width * height {
            let base = index * 4
            for channel in 0 ..< 4 {
                pixels[base + channel] = UInt8((Float(pixels[base + channel]) * factors[channel]).rounded())
            }
        }
        return context.makeImage()
    }

    static func whatThisLayout(_ color: NSColor) -> TextViewLayout {
        let key = "\(color.argb)|\(System.backingScale)"
        if let cached = whatThisLayouts[key] { return cached }
        if whatThisLayouts.count >= 16 { whatThisLayouts.removeAll(keepingCapacity: true) }
        let layout = TextViewLayout(.initialize(string: L.chat.adWhatThis, color: color, font: .normal(.small)), alignment: .center)
        layout.measure(width: .greatestFiniteMagnitude)
        whatThisLayouts[key] = layout
        return layout
    }

    static func icon(_ key: String, _ make: () -> CGImage?) -> CGImage? {
        if let cached = icons[key] { return cached }
        guard let image = make() else { return nil }
        if icons.count >= 32 { icons.removeAll(keepingCapacity: true) }
        icons[key] = image
        return image
    }

    static func addWhatThis(_ layout: WPLayout, container: CGRect, textOrigin: CGPoint, to chrome: inout ChatLoomDrawnChrome) -> Bool {
        guard let ad = layout.parent.adAttribute, ad.canReport else { return true }
        guard let line = layout.textLayout?.lines.first else { return true }
        let color = layout.presentation.activity.main
        let text = whatThisLayout(color)
        let size = NSMakeSize(text.layoutSize.width + 6, text.layoutSize.height + 2)
        let rect = CGRect(x: container.minX + line.frame.maxX + 5, y: container.minY + textOrigin.y + 1, width: size.width, height: size.height)
        guard ChatLoomDrawnChrome.valid(rect),
              chrome.element(.rect("wpWhatThis", rect, color: color.withAlphaComponent(0.2), radius: rect.height / 2)) else { return false }
        let origin = CGPoint(x: rect.minX + round((rect.width - text.layoutSize.width) / 2), y: rect.minY + round((rect.height - text.layoutSize.height) / 2))
        guard chrome.add("wpw", text, at: origin) != nil else { return false }
        chrome.anchor("webpage:whatThis", rect)
        return true
    }

    static func adSettingsFrame(isFragment: Bool, isBubbled: Bool, card: CGRect, content: CGRect, bubble: CGRect) -> CGRect {
        let webpage = card.offsetBy(dx: -content.minX, dy: -content.minY)
        var rect = NSMakeRect(webpage.maxX + content.minX + 10, content.minY + webpage.minY, adSettingsWidth, isFragment ? 69 : 30)
        if isBubbled {
            rect.origin.x += 10
            rect.origin.y = bubble.minY
        }
        return rect
    }

    static func addAdSettings(isFragment: Bool, isBubbled: Bool, card: CGRect, to chrome: inout ChatLoomDrawnChrome) -> Bool {
        let rect = adSettingsFrame(isFragment: isFragment, isBubbled: isBubbled, card: card, content: chrome.content, bubble: chrome.frame)
        guard ChatLoomDrawnChrome.valid(rect),
              chrome.element(.rect("wpAdSettings", rect, color: theme.colors.background, radius: rect.width / 2)) else { return false }
        let gray = theme.colors.grayIcon
        guard let close = icon("adHide|\(gray.argb)|\(System.backingScale)", { TelegramThemeHooks.shared.image(.iconAdHide).precomposed(gray) }) else { return false }
        let closeSize = close.backingSize
        let closeFrame = CGRect(x: rect.minX + (30 - closeSize.width) / 2, y: rect.minY + (30 - closeSize.height) / 2, width: closeSize.width, height: closeSize.height)
        guard chrome.element(ChatLoomDrawnGeneratedImages.element("wpAdClose", close, closeFrame)) else { return false }
        chrome.anchor("webpage:adHide", CGRect(x: rect.minX, y: rect.minY, width: 30, height: 30))
        if isFragment {
            let separator = CGRect(x: rect.minX + 6, y: rect.minY + 33, width: rect.width - 12, height: .borderSize)
            guard chrome.element(.rect("wpAdSeparator", separator, color: gray.withAlphaComponent(0.4))),
                  let more = icon("adMore|\(gray.argb)|\(System.backingScale)", { TelegramThemeHooks.shared.image(.iconAdMore).precomposed(gray) }) else { return false }
            let moreSize = more.backingSize
            let moreFrame = CGRect(x: rect.minX + (30 - moreSize.width) / 2, y: rect.minY + 36 + (30 - moreSize.height) / 2, width: moreSize.width, height: moreSize.height)
            guard chrome.element(ChatLoomDrawnGeneratedImages.element("wpAdMore", more, moreFrame)) else { return false }
            chrome.anchor("webpage:adMore", CGRect(x: rect.minX, y: rect.minY + 36, width: 30, height: 30))
        }
        return true
    }

    static func giftFrame(contentRect: NSRect, textFrame: NSRect) -> NSRect {
        WPMediaLayout.giftBackgroundFrame(contentRect: contentRect, textFrame: textFrame)
    }

    static func giftName(_ gift: StarGift.UniqueGift, centerY: CGFloat, context: any AccountContextProtocol) -> String? {
        giftName(gift, style: .item(giftCenterY: centerY, cornerRadius: giftCornerRadius), context: context)
    }

    static func giftName(_ gift: StarGift.UniqueGift, style: UniqueGiftBackgroundStyle, context: any AccountContextProtocol) -> String? {
        guard let content = UniqueGiftBackgroundContent(gift: gift) else { return nil }
        let backdrop = UniqueGiftLoomImages.name(content, style: style)
        let name = "\(ChatLoomDrawnWebpage.imagePrefix)gift:\(backdrop)"
        if ChatLoomDrawnWebpage.entry(name) != nil { return name }
        let key = ObjectIdentifier(context.account)
        let source: UniqueGiftLoomImages
        if let current = giftSources[key] {
            source = current
        } else {
            source = UniqueGiftLoomImages(context: context)
            if giftSources.count >= 4 { giftSources.removeAll(keepingCapacity: true) }
            giftSources[key] = source
        }
        _ = source.backdrop(content, style: style)
        let patternId = content.pattern?.fileId
        return ChatLoomDrawnWebpage.store(name, .custom({ size, scale, deliver in
            let request = source.loadImage(backdrop, size: size, scale: scale, update: { image, _ in
                guard let image else { return }
                deliver(image, patternId.map { UniqueGiftPatternGlyphs.shared.cachedGlyph(fileId: $0) != nil } ?? true)
            })
            return { request?.cancel() }
        }))
    }

    static let giftPressScale: CGFloat = ChatLoomDrawnRowChrome.buttonPressScale

    static func giftElement(backdrop: (String, CGRect)?, media: CGRect, token: String, still: String? = nil) -> ChatLoomDrawnElement {
        let frame = backdrop.map { $0.1.union(media) } ?? media
        var element = still.map { ChatLoomDrawnElement.source("wpGift", $0, frame, mode: "stretch") }
            ?? ChatLoomDrawnElement.media("wpGift", kind: "wp", argument: "node.\(token)", frame)
        element.custom = "wpGift"
        let gift = backdrop?.1 ?? .zero
        element.extra = [
            "gn": .string(backdrop?.0 ?? ""),
            "gx": ChatLoomDrawnRecord.number(gift.minX - frame.minX), "gy": ChatLoomDrawnRecord.number(gift.minY - frame.minY),
            "gw": ChatLoomDrawnRecord.number(gift.width), "gh": ChatLoomDrawnRecord.number(gift.height),
            "mx": ChatLoomDrawnRecord.number(media.minX - frame.minX), "my": ChatLoomDrawnRecord.number(media.minY - frame.minY),
            "mw": ChatLoomDrawnRecord.number(media.width), "mh": ChatLoomDrawnRecord.number(media.height),
            "ps": ChatLoomDrawnRecord.number(giftPressScale), "still": .bool(still != nil)
        ]
        return element
    }

    static func gradientName(_ colors: [NSColor], rotation: Int32?) -> String {
        let name = "\(ChatLoomDrawnWebpage.imagePrefix)grad:\(colors.map { String($0.argb) }.joined(separator: ",")):\(rotation ?? 0)"
        if ChatLoomDrawnWebpage.entry(name) != nil { return name }
        return ChatLoomDrawnWebpage.store(name, .custom({ size, scale, deliver in
            deliver(ChatLoomDrawnWebpageMedia.gradientImage(colors, rotation: rotation, size: size, scale: scale), true)
            return nil
        }))
    }

    static func gradientPoints(size: CGSize, rotation: Int32?) -> (start: CGPoint, end: CGPoint) {
        let angle = CGFloat(rotation ?? 0) * CGFloat.pi / 180.0
        let x = size.width * sin(angle) / size.height
        let y = cos(angle)
        let length = x * x + y * y
        let dx = x / length / 2.0
        let dy = y / length / 2.0
        return (CGPoint(x: 0.5 - dx, y: 0.5 - dy), CGPoint(x: 0.5 + dx, y: 0.5 + dy))
    }

    static func gradientImage(_ colors: [NSColor], rotation: Int32?, size: CGSize, scale: CGFloat) -> CGImage? {
        guard size.width > 0, size.height > 0, let top = colors.first, let bottom = colors.last else { return nil }
        let space = CGColorSpaceCreateDeviceRGB()
        guard let from = bottom.withAlphaComponent(1).cgColor.converted(to: space, intent: .defaultIntent, options: nil)?.components, from.count == 4,
              let to = top.withAlphaComponent(1).cgColor.converted(to: space, intent: .defaultIntent, options: nil)?.components, to.count == 4 else { return nil }
        let count = 9
        var stops: [CGColor] = []
        var locations: [CGFloat] = []
        for index in 0 ..< count {
            let fraction = CGFloat(index) / CGFloat(count - 1)
            var components = (0 ..< 4).map { from[$0] + (to[$0] - from[$0]) * fraction }
            guard let color = CGColor(colorSpace: space, components: &components) else { return nil }
            stops.append(color)
            locations.append(fraction)
        }
        guard let gradient = CGGradient(colorsSpace: space, colors: stops as CFArray, locations: locations) else { return nil }
        let points = gradientPoints(size: size, rotation: rotation)
        return generateImage(size, contextGenerator: { size, ctx in
            ctx.clear(CGRect(origin: .zero, size: size))
            ctx.addPath(CGPath(roundedRect: CGRect(origin: .zero, size: size), cornerWidth: .cornerRadius, cornerHeight: .cornerRadius, transform: nil))
            ctx.clip()
            ctx.drawLinearGradient(gradient, start: CGPoint(x: points.start.x * size.width, y: points.start.y * size.height),
                                   end: CGPoint(x: points.end.x * size.width, y: points.end.y * size.height),
                                   options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }, scale: scale)
    }

    static func wallpaperElement(_ id: String, colors: [NSColor], frame: CGRect) -> ChatLoomDrawnElement {
        var element = ChatLoomDrawnElement.rect(id, frame, color: .clear, radius: .cornerRadius)
        element.custom = "wpWall"
        element.extra = ["gc": .list(colors.map { .string(ChatLoomTextBubble.color($0.withAlphaComponent(1))) })]
        return element
    }

    static func shimmerElement(_ id: String, frame: CGRect) -> ChatLoomDrawnElement {
        var element = ChatLoomDrawnElement.rect(id, frame, color: theme.colors.grayForeground, radius: 4)
        element.custom = "wpShimmer"
        element.extra = ["sb": .string(ChatLoomTextBubble.color(shimmerBase)), "ss": .string(ChatLoomTextBubble.color(shimmerShine))]
        return element
    }

    static func textNodeName(_ node: (TextNodeLayout, TextNode), token: String) -> String {
        let size = node.0.size
        return ChatLoomDrawnWebpage.store("\(ChatLoomDrawnWebpage.imagePrefix)node:\(token):\(size.width)x\(size.height)", .textNode(node.0, node.1))
    }

    static func isSensitive(_ parent: Message, context: any AccountContextProtocol) -> Bool {
        parent.isSensitiveContent(platform: "ios", contentSettings: context.contentSettings) && !context.contentConfig.sensitiveContentEnabled
    }

    static func isSpoilered(_ parent: Message, context: any AccountContextProtocol) -> Bool {
        parent.isMediaSpoilered || isSensitive(parent, context: context)
    }

    static func isSpoiler(_ layout: WPMediaLayout) -> Bool {
        isSpoilered(layout.parent, context: layout.context) && layout.parameters?.isRevealed == false
    }

    enum Kind {
        case photo(TelegramMediaImage)
        case document(TelegramMediaFile, ChatFileLayoutParameters)
        case music(TelegramMediaFile, ChatMediaMusicLayoutParameters)
        case voice(TelegramMediaFile, ChatMediaVoiceLayoutParameters)
        case hiddenVideo(TelegramMediaFile)
        case stillVideo(TelegramMediaFile, ChatMediaLayoutParameters)
        case sticker(TelegramMediaFile)
        case liveSticker(TelegramMediaFile)
        case node
    }

    static func kind(_ layout: WPMediaLayout) -> Kind? {
        if let image = layout.media as? TelegramMediaImage {
            return .photo(image)
        }
        guard let file = layout.media as? TelegramMediaFile else { return nil }
        let type = ObjectIdentifier(layout.contentNode())
        if type == ObjectIdentifier(ChatFileContentView.self) {
            guard let parameters = layout.parameters as? ChatFileLayoutParameters, parameters.name != nil else { return nil }
            return .document(file, parameters)
        }
        if type == ObjectIdentifier(ChatMusicContentView.self) {
            guard let parameters = layout.parameters as? ChatMediaMusicLayoutParameters else { return nil }
            return .music(file, parameters)
        }
        if type == ObjectIdentifier(ChatVoiceContentView.self) {
            guard let parameters = layout.parameters as? ChatMediaVoiceLayoutParameters, parameters.transcribeData == nil else { return nil }
            return .voice(file, parameters)
        }
        if (file.isVideo || file.isAnimated), type == ObjectIdentifier(ChatInteractiveContentView.self), isSpoiler(layout) || layout.parent.containsSecretMedia {
            return .hiddenVideo(file)
        }
        if type == ObjectIdentifier(ChatInteractiveContentView.self), let parameters = layout.parameters,
           file.isVideo || file.isAnimated, !file.isInstantVideo, layout.parent.autoremoveAttribute == nil {
            return .stillVideo(file, parameters)
        }
        if type == ObjectIdentifier(StickerMediaContentView.self), file.isAnimatedSticker || file.isVideoSticker || file.isWebm {
            return .liveSticker(file)
        }
        if type == ObjectIdentifier(StickerMediaContentView.self), file.isChatStaticSticker,
           !file.isAnimatedSticker, !file.isVideoSticker, !file.isWebm {
            return .sticker(file)
        }
        if file.isVideo || file.isAnimated || file.isAnimatedSticker || file.isVideoSticker || type == ObjectIdentifier(StickerMediaContentView.self) {
            return .node
        }
        return nil
    }

    static let liveBadgeOrigin = CGPoint(x: 8, y: 8)
    static let sensitiveHeight: CGFloat = 30
    static let countInset: CGFloat = 10
    static let countMaxWidth: CGFloat = 40
    static let voiceLeftInset: CGFloat = 50
    static let voiceWaveformHeight: CGFloat = 20
    private static var sensitiveLayouts: [String: TextViewLayout] = [:]
    private static var countLayouts: [String: TextViewLayout] = [:]
    private static var waveforms: [String: CGImage] = [:]

    static func sensitiveLayout() -> TextViewLayout {
        let key = "\(L.chat.sensitiveContent)|\(System.backingScale)"
        if let cached = sensitiveLayouts[key] { return cached }
        if sensitiveLayouts.count >= 8 { sensitiveLayouts.removeAll(keepingCapacity: true) }
        let layout = TextViewLayout(.initialize(string: L.chat.sensitiveContent, color: NSColor.white, font: .medium(.text)))
        layout.measure(width: .greatestFiniteMagnitude)
        sensitiveLayouts[key] = layout
        return layout
    }

    static func sensitiveIcon() -> CGImage? {
        icon("sensitive|\(System.backingScale)") { TelegramThemeHooks.shared.image(.iconMediaSensitiveContent).precomposed(.white) }
    }

    struct SensitivePill: Equatable {
        let frame: CGRect
        let icon: CGRect
        let text: CGPoint
    }

    static func sensitivePill(in size: NSSize, textSize: NSSize, iconSize: NSSize) -> SensitivePill {
        let width = textSize.width + 25 + iconSize.width
        let frame = CGRect(x: round((size.width - width) / 2), y: round((size.height - sensitiveHeight) / 2), width: width, height: sensitiveHeight)
        let icon = CGRect(x: 10, y: round((sensitiveHeight - iconSize.height) / 2), width: iconSize.width, height: iconSize.height)
        return SensitivePill(frame: frame, icon: icon, text: CGPoint(x: icon.maxX + 5, y: round((sensitiveHeight - textSize.height) / 2)))
    }

    static func spoilerElement(_ id: String, frame: CGRect, corners: ImageCorners, pill: SensitivePill?, icon: CGImage?) -> ChatLoomDrawnElement {
        var element = ChatLoomDrawnElement.rect(id, frame, color: .clear)
        element.corners = .init(corners.topLeft.corner, corners.topRight.corner, corners.bottomLeft.corner, corners.bottomRight.corner)
        element.continuous = false
        element.custom = "wpSpoiler"
        var extra: [String: Value] = ["ru": .double(Double(corners.topLeft.corner))]
        if let pill {
            extra["pw"] = .double(Double(pill.frame.width))
            extra["ph"] = .double(Double(pill.frame.height))
            extra["px"] = .double(Double(pill.frame.minX))
            extra["py"] = .double(Double(pill.frame.minY))
            extra["pn"] = .string(icon.map(ChatLoomDrawnGeneratedImages.name) ?? "")
            extra["pix"] = .double(Double(pill.icon.minX))
            extra["piy"] = .double(Double(pill.icon.minY))
            extra["piw"] = .double(Double(pill.icon.width))
            extra["pih"] = .double(Double(pill.icon.height))
        } else {
            extra["pw"] = .double(0)
            extra["ph"] = .double(0)
            extra["px"] = .double(0)
            extra["py"] = .double(0)
            extra["pn"] = .string("")
            extra["pix"] = .double(0)
            extra["piy"] = .double(0)
            extra["piw"] = .double(0)
            extra["pih"] = .double(0)
        }
        element.extra = extra
        return element
    }

    static func addSpoiler(rect: CGRect, corners: ImageCorners, sensitive: Bool, id: String = "wpSpoiler",
                           anchor: String = "webpage:spoiler", to chrome: inout ChatLoomDrawnChrome) -> Bool {
        var pill: SensitivePill?
        var icon: CGImage?
        if sensitive {
            let text = sensitiveLayout()
            guard let image = sensitiveIcon() else { return false }
            let value = sensitivePill(in: rect.size, textSize: text.layoutSize, iconSize: image.backingSize)
            pill = value
            icon = image
            guard chrome.add(id + ".label", text, at: CGPoint(x: rect.minX + value.frame.minX + value.text.x, y: rect.minY + value.frame.minY + value.text.y)) != nil else { return false }
        }
        guard chrome.element(spoilerElement(id, frame: rect, corners: corners, pill: pill, icon: icon)) else { return false }
        chrome.anchor(anchor, rect)
        return true
    }

    static func hiddenPreviewName(_ image: TelegramMediaImage, parent: Message, account: Account, size: NSSize, corners: ImageCorners, token: String) -> String? {
        guard let imageToken = ChatLoomDrawnWebpage.mediaToken(image.imageId) else { return nil }
        let arguments = TransformImageArguments(corners: corners, imageSize: size, boundingSize: size, intrinsicInsets: NSEdgeInsets())
        let reference = ImageMediaReference.message(message: MessageReference(parent), media: image)
        return ChatLoomDrawnWebpage.store("\(ChatLoomDrawnWebpage.imagePrefix)ink:\(token):\(imageToken):\(ChatLoomDrawnWebpage.argumentsToken(arguments))", .transform(signal: { scale in
            chatSecretPhoto(account: account, imageReference: reference, scale: scale)
        }, arguments: arguments))
    }

    static func countLayout(_ text: String) -> TextViewLayout {
        let key = "\(text)|\(System.backingScale)"
        if let cached = countLayouts[key] { return cached }
        if countLayouts.count >= 32 { countLayouts.removeAll(keepingCapacity: true) }
        let layout = TextViewLayout(.initialize(string: text, color: .white, font: .normal(10.0)), maximumNumberOfLines: 1, truncationType: .end, alwaysStaticItems: true)
        layout.measure(width: countMaxWidth)
        countLayouts[key] = layout
        return layout
    }

    struct CountAccessory: Equatable {
        let frame: CGRect
        let text: CGPoint
    }

    static func countAccessory(imageSize: NSSize, textSize: NSSize, scale: CGFloat) -> CountAccessory {
        let size = NSMakeSize(min(textSize.width + 12, countMaxWidth), textSize.height + 6)
        let frame = CGRect(x: imageSize.width - size.width - countInset, y: countInset, width: size.width, height: size.height)
        let y = round((size.height - textSize.height) / 2) + (scale == 2 ? 0.5 : 1)
        return CountAccessory(frame: frame, text: CGPoint(x: 6, y: y))
    }

    static func addCount(_ count: Int, image rect: CGRect, to chrome: inout ChatLoomDrawnChrome) -> Bool {
        let text = countLayout(L.chat.webpageMediaCount1(1, count))
        let accessory = countAccessory(imageSize: rect.size, textSize: text.layoutSize, scale: System.backingScale)
        let frame = accessory.frame.offsetBy(dx: rect.minX, dy: rect.minY)
        var element = ChatLoomDrawnElement.rect("wpCount", frame, color: .blackTransparent, radius: frame.height / 2)
        if theme.shouldBlurService, !TelegramUtilsHooks.shared.isLite(.blur) {
            element.color = .clear
            element.material = theme.blurServiceColor
            element.clip = true
        }
        guard chrome.element(element),
              chrome.add("wpcount", text, at: CGPoint(x: frame.minX + accessory.text.x, y: frame.minY + accessory.text.y)) != nil else { return false }
        return true
    }

    static func waveformImage(_ waveform: AudioWaveform?, width: CGFloat, color: NSColor, scale: CGFloat) -> CGImage? {
        let size = NSMakeSize(width, voiceWaveformHeight)
        guard size.width > 0, scale > 0 else { return nil }
        let identity = waveform.map { "\(ObjectIdentifier($0).hashValue)" } ?? "none"
        let key = "\(identity)|\(width)|\(color.argb)|\(scale)"
        if let cached = waveforms[key] { return cached }
        let peaks = waveformPeaks(waveform, width: width)
        let image = generateImage(size, contextGenerator: { size, ctx in
            ctx.clear(CGRect(origin: .zero, size: size))
            ctx.translateBy(x: 0, y: size.height)
            ctx.scaleBy(x: 1, y: -1)
            drawWaveform(peaks, size: size, color: color, in: ctx)
        }, scale: scale)
        guard let image else { return nil }
        if waveforms.count >= 64 { waveforms.removeAll(keepingCapacity: true) }
        waveforms[key] = image
        return image
    }

    static func waveformPeaks(_ waveform: AudioWaveform?, width: CGFloat) -> [CGFloat]? {
        guard let waveform else { return nil }
        let sampleWidth: CGFloat = 2
        let distance: CGFloat = 2
        guard width.isFinite, width >= sampleWidth + distance else { return [] }
        let count = Int(floor(width / (sampleWidth + distance)))
        var peaks = [UInt16](repeating: 0, count: count)
        var maximum: UInt16 = 0
        let samples = waveform.samples
        let sourceCount = samples.count / 2
        for index in 0 ..< sourceCount {
            let offset = samples.startIndex + index * 2
            let sample = UInt16(samples[offset]) | (UInt16(samples[offset + 1]) << 8)
            maximum = max(maximum, sample)
            let bucket = index * count / sourceCount
            peaks[bucket] = max(peaks[bucket], sample)
        }
        let inverse = 1.0 / max(1.0, CGFloat(maximum))
        return peaks.map { CGFloat($0) * inverse }
    }

    static func drawWaveform(_ peaks: [CGFloat]?, size: NSSize, color: NSColor, in ctx: CGContext) {
        let sampleWidth: CGFloat = 2
        let halfSampleWidth: CGFloat = 1
        let distance: CGFloat = 2
        ctx.setFillColor(color.cgColor)
        guard let peaks else {
            ctx.fill(NSMakeRect(halfSampleWidth, size.height - sampleWidth, size.width - sampleWidth, sampleWidth))
            ctx.fillEllipse(in: NSMakeRect(0.0, size.height - sampleWidth, sampleWidth, sampleWidth))
            ctx.fillEllipse(in: NSMakeRect(size.width - sampleWidth, size.height - sampleWidth, sampleWidth, sampleWidth))
            return
        }
        let peakHeight: CGFloat = 12.0
        for (i, peak) in peaks.enumerated() {
            let offset = CGFloat(i) * (sampleWidth + distance)
            var sampleHeight = peak * peakHeight
            if abs(sampleHeight) > peakHeight {
                sampleHeight = peakHeight
            }
            let adjustedSampleHeight = sampleHeight - sampleWidth * 1.5
            if adjustedSampleHeight.isLessThanOrEqualTo(sampleWidth) {
                ctx.fillEllipse(in: CGRect(x: offset, y: size.height - sampleWidth, width: sampleWidth, height: sampleWidth))
            } else {
                let adjustedRect = CGRect(x: offset, y: size.height - adjustedSampleHeight, width: sampleWidth, height: adjustedSampleHeight - halfSampleWidth)
                ctx.fillEllipse(in: CGRect(x: adjustedRect.minX, y: adjustedRect.minY - halfSampleWidth, width: sampleWidth, height: sampleWidth))
                ctx.fillEllipse(in: CGRect(x: adjustedRect.minX, y: adjustedRect.maxY - halfSampleWidth, width: sampleWidth, height: sampleWidth))
                ctx.fill(adjustedRect)
            }
        }
    }

    static func voiceWaveformFrame(_ parameters: ChatMediaVoiceLayoutParameters) -> CGRect {
        let center = floorToScreenPixels(System.backingScale, 40 / 2.0)
        return CGRect(x: voiceLeftInset, y: center - voiceWaveformHeight - 2, width: parameters.waveformWidth, height: voiceWaveformHeight)
    }

    static func addVoice(_ file: TelegramMediaFile, parameters: ChatMediaVoiceLayoutParameters, layout: WPMediaLayout, rect: CGRect, token: String, to chrome: inout ChatLoomDrawnChrome) -> Bool {
        guard ChatLoomDrawnRichMediaStatus.addVoice(file, parameters: parameters, message: layout.parent, slot: "wp", rect: rect, id: "wpVoice", to: &chrome) else { return false }
        chrome.anchor("webpage:media", rect)
        return true
    }

    static func modelTop(_ parameters: ChatFileLayoutParameters, file: TelegramMediaFile, height: CGFloat) -> CGFloat {
        guard parameters.hasModelPreview, ChatModelPreviewHooks.shared != nil else { return 0 }
        return max(0, height - (file.previewRepresentations.isEmpty ? 40 : 70))
    }

    static func photoArguments(_ image: TelegramMediaImage, size: NSSize, parameters: ChatMediaLayoutParameters?, positionFlags: LayoutPositionFlags?, grouped: Bool) -> TransformImageArguments {
        let corners = ImageCorners.chatMedia(positionFlags, bubble: parameters?.bubbleCorners(), inner: .cornerRadius)
        let dimensions = image.representationForDisplayAtSize(PixelDimensions(size))?.dimensions.size ?? size
        let blurBackground = !grouped && parameters?.fillContent != true
        return TransformImageArguments(corners: corners, imageSize: blurBackground ? dimensions.aspectFitted(size) : dimensions.aspectFilled(size), boundingSize: size, intrinsicInsets: NSEdgeInsets(), resizeMode: blurBackground ? .blurBackground : .none)
    }

    static func addPhoto(_ image: TelegramMediaImage, parent: Message, account: Account, rect: CGRect, arguments: TransformImageArguments, id: String, token: String,
                         secret: Bool = false, protected: Bool = false, automatic: Bool = false, to chrome: inout ChatLoomDrawnChrome) -> Bool {
        guard let imageToken = ChatLoomDrawnWebpage.mediaToken(image.imageId) else { return false }
        let reference = ImageMediaReference.message(message: MessageReference(parent), media: image)
        let name = ChatLoomDrawnWebpage.store("\(ChatLoomDrawnWebpage.imagePrefix)\(secret ? "sphoto" : "photo"):\(token):\(imageToken):\(automatic):\(ChatLoomDrawnWebpage.argumentsToken(arguments))", .transform(signal: { scale in
            secret ? chatSecretPhoto(account: account, imageReference: reference, scale: scale)
                : chatMessagePhoto(account: account, imageReference: reference, scale: scale, autoFetchFullSize: automatic)
        }, arguments: arguments))
        var element = ChatLoomDrawnElement.source(id, name, rect, mode: "stretch")
        if protected { element.extra["pc"] = .bool(true) }
        return chrome.element(element)
    }

    static func addLivePhoto(_ image: TelegramMediaImage, rect: CGRect, arguments: TransformImageArguments,
                             id: String, media: String, to chrome: inout ChatLoomDrawnChrome) -> Bool {
        guard image.video != nil, ChatLoomDrawnChrome.valid(rect) else { return true }
        let dimensions = image.representationForDisplayAtSize(PixelDimensions(rect.size))?.dimensions.size ?? rect.size
        let size = arguments.resizeMode == .blurBackground ? dimensions.aspectFitted(rect.size) : rect.size
        let scale = System.backingScale
        let frame = CGRect(x: rect.minX + floorToScreenPixels(scale, (rect.width - size.width) / 2),
                           y: rect.minY + floorToScreenPixels(scale, (rect.height - size.height) / 2), width: size.width, height: size.height)
        let badge = theme.icons.livePhotoBadge
        let badgeFrame = CGRect(origin: CGPoint(x: rect.minX + liveBadgeOrigin.x, y: rect.minY + liveBadgeOrigin.y), size: badge.backingSize)
        return chrome.element(.media(id, kind: "wp", argument: media, frame))
            && chrome.element(ChatLoomDrawnGeneratedImages.element(id + "Badge", badge, badgeFrame))
    }

    static func fetchesFullPhoto(_ image: TelegramMediaImage, parent: Message, parameters: ChatMediaLayoutParameters?, hidden: Bool) -> Bool {
        guard !hidden, let parameters, !image.isLocalResource else { return false }
        if LockdownContentPolicy.restrictsAutomaticMedia, !LockdownContentPolicy.trusts(parent) { return false }
        return parameters.automaticDownloadFunc(parent)
    }

    static func previewParent(_ parent: Message) -> Message {
        ChatLoomDrawnRichActions.isPending(parent) ? parent.withUpdatedFlags(parent.flags.subtracting([.Unsent, .Sending])) : parent
    }

    static func addVideoStill(_ file: TelegramMediaFile, parameters: ChatMediaLayoutParameters, parent: Message, context: any AccountContextProtocol,
                              rect: CGRect, position: LayoutPositionFlags?, token: String, slot: String, player: String? = nil, to chrome: inout ChatLoomDrawnChrome) -> Bool {
        guard let item = chrome.rowItem else { return false }
        let id = "wpVideoStill." + slot
        let grouped = position != nil
        let blur = !grouped && parameters.fillContent != true
        let corners = ImageCorners.chatMedia(position, bubble: parameters.bubbleCorners(), inner: .cornerRadius)
        let size = rect.size
        let dimensions = file.videoCover?.representationForDisplayAtSize(PixelDimensions(size))?.dimensions.size ?? file.dimensions?.size ?? size
        let arguments = TransformImageArguments(corners: corners, imageSize: blur ? dimensions.aspectFitted(size) : dimensions.aspectFilled(size),
                                                boundingSize: size, intrinsicInsets: NSEdgeInsets(), resizeMode: blur ? .blurBackground : .none)
        let reference = FileMediaReference.message(message: MessageReference(parent), media: file)
        let account = context.account
        let name = ChatLoomDrawnWebpage.store(ChatLoomDrawnWebpage.imagePrefix + "video:\(token):\(file.resource.id.stringRepresentation):\(ChatLoomDrawnWebpage.argumentsToken(arguments))",
                                             .transform(signal: { scale in
            chatMessageVideo(account: account, fileReference: reference, scale: scale)
        }, arguments: arguments))
        var image = ChatLoomDrawnElement.source(id, name, rect, mode: "stretch")
        if parameters.isProtected { image.extra["pc"] = .bool(true) }
        guard chrome.element(image) else { return false }
        if let player {
            guard chrome.element(.media(id + ".player", kind: "wp", argument: player, rect)) else { return false }
        }
        let resourceKey = file.resource.id.stringRepresentation
        let snapshot = ChatLoomDrawnRichStatus.snapshot("video:\(ChatLoomDrawnRichMediaStatus.messageId(parent)):\(slot):\(resourceKey)", item: item) {
            Signal { subscriber in
                let disposables = DisposableSet()
                disposables.add(ChatLoomDrawnRichMediaStatus.fileSignal(file, message: parent, context: context, approximate: true, archives: false)
                    .start(next: subscriber.putNext, completed: subscriber.putCompletion))
                for fetch in ChatLoomVisualBubble.fetches(file, parent: parent, parameters: parameters, context: context) {
                    disposables.add(fetch())
                }
                return disposables
            }
        }
        guard let status = snapshot?.status else { return true }
        let hls = isHLSVideo(file: file)
        let streamable = !parent.flags.contains(.Failed) && !parent.flags.contains(.Unsent) && file.isStreamable
            && parent.id.peerId.namespace != Namespaces.Peer.SecretChat
        let display = ChatLoomVisualBubble.Status(streamable ? .Local : status, status)
        let autoplaying: Bool
        if player != nil, case .Local = status { autoplaying = true } else { autoplaying = false }
        if !hls, !autoplaying, let progress = ChatLoomVisualBubble.progress(display, isVideo: true, grouped: grouped, sentGrouped: false) {
            let diameter: CGFloat = grouped ? 30 : 40
            let button = CGRect(x: rect.midX - diameter / 2, y: rect.midY - diameter / 2, width: diameter, height: diameter)
            let radial = ChatLoomDrawnRichMediaStatus.Radial(state: progress.state, progress: progress.value)
            guard chrome.element(ChatLoomDrawnRichMediaStatus.dark(id + ".progress", radial, frame: button)) else { return false }
            if progress.state != "play" { chrome.anchor("webpage:videoTransfer:\(slot)", button) }
        }
        if rect.height > 80, rect.width > 10 {
            let width = rect.width - 10
            let text = ChatLoomVisualBubble.accessoryText(file: file, status: status, player: nil, maxWidth: width, parent: parent)
            let badge = ChatLoomVisualBubble.accessory(text: text, maxWidth: width, status: status, isStreamable: streamable && !hls,
                                                       isCompact: grouped || file.isAnimated || rect.width < 200 || hls, isBuffering: false, scale: System.backingScale)
            let frame = badge.frame.offsetBy(dx: rect.minX, dy: rect.minY)
            var background = ChatLoomDrawnElement.rect(id + ".badge", frame, color: badge.color, radius: badge.radius)
            if badge.blur { background.material = badge.color }
            guard chrome.element(background),
                  chrome.add(id + ".duration", badge.text, at: CGPoint(x: frame.minX + badge.textOrigin.x, y: frame.minY + badge.textOrigin.y),
                             morph: true) != nil else { return false }
            if let icon = badge.download {
                let frame = icon.frame.offsetBy(dx: frame.minX, dy: frame.minY)
                guard chrome.element(ChatLoomDrawnGeneratedImages.element(id + ".download", icon.image, frame)) else { return false }
                chrome.anchor("webpage:videoTransfer:\(slot)", frame.insetBy(dx: -4, dy: -4))
            } else if let ring = badge.ring {
                let frame = ring.offsetBy(dx: frame.minX, dy: frame.minY)
                let radial = ChatLoomDrawnRichMediaStatus.Radial(state: "fetching", progress: badge.ringValue)
                guard chrome.element(.circle(id + ".track", frame.insetBy(dx: 2, dy: 2), color: nil, border: .white.withAlphaComponent(0.3), width: 2)),
                      chrome.element(ChatLoomDrawnRichMediaStatus.radial(id + ".download", radial, frame: frame, background: .clear, foreground: .white)) else { return false }
                chrome.anchor("webpage:videoTransfer:\(slot)", frame.insetBy(dx: -3, dy: -3))
            }
        }
        return true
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
            let image = TelegramMediaImage(imageId: file.fileId, representations: file.previewRepresentations, immediateThumbnailData: file.immediateThumbnailData, reference: nil, partialReference: nil, flags: TelegramMediaImageFlags())
            let corners = ImageCorners.chatMedia(nil, bubble: layout.parameters?.bubbleCorners(), inner: .cornerRadius)
            let spoiler = isSpoiler(layout)
            let sensitive = isSensitive(layout.parent, context: layout.context)
            let fileReference = FileMediaReference.message(message: MessageReference(layout.parent), media: file)
            guard let fileToken = ChatLoomDrawnWebpage.mediaToken(file.id) else { return false }
            let dimensions = file.dimensions?.size ?? rect.size
            let blur = layout.parameters?.fillContent != true
            let arguments = TransformImageArguments(corners: corners, imageSize: blur ? dimensions.aspectFitted(rect.size) : dimensions.aspectFilled(rect.size), boundingSize: rect.size, intrinsicInsets: NSEdgeInsets(), resizeMode: blur ? .blurBackground : .none)
            let videoName = ChatLoomDrawnWebpage.store("\(ChatLoomDrawnWebpage.imagePrefix)svideo:\(token):\(fileToken):\(ChatLoomDrawnWebpage.argumentsToken(arguments))", .transform(signal: { scale in
                chatSecretMessageVideo(account: account, fileReference: fileReference, scale: scale)
            }, arguments: arguments))
            guard chrome.element(.source("wpVideo", videoName, rect, mode: "stretch")) else { return false }
            if spoiler {
                guard let name = hiddenPreviewName(image, parent: layout.parent, account: account, size: rect.size, corners: corners, token: token),
                      chrome.element(.source("wpInk", name, rect, mode: "stretch")),
                      addSpoiler(rect: rect, corners: corners, sensitive: sensitive, to: &chrome) else { return false }
            }
            if !(spoiler && sensitive) {
                let status = CGRect(x: rect.midX - 20, y: rect.midY - 20, width: 40, height: 40)
                guard ChatLoomDrawnRichMediaStatus.addHidden(file, message: layout.parent, slot: "wp", frame: status, id: "wpHiddenStatus", secret: layout.parent.containsSecretMedia,
                                                             approximate: layout.approximateSynchronousValue, to: &chrome) else { return false }
            }
        case let .stillVideo(file, parameters):
            chrome.anchor("webpage:media", rect)
            return addVideoStill(file, parameters: parameters, parent: previewParent(layout.parent), context: layout.context,
                                 rect: rect, position: nil, token: token, slot: "main", player: parameters.autoplay ? "video.\(token)" : nil, to: &chrome)
        case let .voice(file, parameters):
            guard addVoice(file, parameters: parameters, layout: layout, rect: rect, token: token, to: &chrome) else { return false }
        case let .document(file, parameters):
            guard addDocument(file, parameters: parameters, layout: layout, rect: rect, token: token, to: &chrome) else { return false }
            chrome.anchor("webpage:media", rect)
            if !parameters.isCopyProtected, let action = chrome.extras.parts.last(where: { $0.suffix == "wpFile.as" }) {
                chrome.anchor("webpage:save", CGRect(origin: action.text.origin, size: action.text.drawingSize))
            }
            return true
        case let .music(file, parameters):
            guard addMusic(file, parameters: parameters, parent: layout.parent, account: account, rect: rect,
                           token: token, slot: "wp", id: "wpMusic", to: &chrome) else { return false }
        case let .sticker(file):
            guard chrome.element(ChatLoomDrawnWebpage.staticSticker(file, id: "wpStillSticker", frame: rect, account: account, small: false)) else { return false }
        case .liveSticker:
            guard chrome.element(.media("wpLiveSticker", kind: "wp", argument: "sticker.\(token)", rect)) else { return false }
        case .node:
            guard chrome.element(.media("wpNode", kind: "wp", argument: "node.\(token)", rect)) else { return false }
        }
        chrome.anchor("webpage:media", rect)
        return true
    }

    static func addDocument(_ file: TelegramMediaFile, parameters: ChatFileLayoutParameters, layout: WPMediaLayout, rect: CGRect, token: String, to chrome: inout ChatLoomDrawnChrome) -> Bool {
        guard let name = parameters.name else { return false }
        let hasThumb = !file.previewRepresentations.isEmpty
        let leftInset: CGFloat = hasThumb ? 80 : 50
        let top = modelTop(parameters, file: file, height: rect.height)
        let center = top + floorToScreenPixels(System.backingScale, (rect.height - top) / 2)
        if top > 0 {
            let model = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: max(0, top - ChatFileLayoutParameters.modelPreviewSpacing))
            guard ChatLoomDrawnChrome.valid(model), chrome.element(.media("wpModel", kind: "wp", argument: "model.\(token)", model)) else { return false }
            chrome.anchor("webpage:model", model)
        }
        if hasThumb {
            let thumb = CGRect(x: rect.minX, y: rect.minY + top, width: 70, height: 70)
            let arguments = TransformImageArguments(corners: ImageCorners(radius: 8), imageSize: file.previewRepresentations[0].dimensions.size, boundingSize: NSMakeSize(70, 70), intrinsicInsets: NSEdgeInsets())
            let account = layout.context.account
            let reference = FileMediaReference.message(message: MessageReference(layout.parent), media: file)
            guard let fileToken = ChatLoomDrawnWebpage.mediaToken(file.id) else { return false }
            let thumbName = ChatLoomDrawnWebpage.store("\(ChatLoomDrawnWebpage.imagePrefix)fthumb:\(token):\(fileToken):\(ChatLoomDrawnWebpage.argumentsToken(arguments))", .transform(signal: { scale in
                chatMessageImageFile(account: account, fileReference: reference, progressive: false, scale: scale, synchronousLoad: false)
            }, arguments: arguments))
            guard chrome.element(.source("wpFileThumb", thumbName, thumb, mode: "stretch")) else { return false }
        }
        let nameFrame = CGRect(x: rect.minX + leftInset, y: rect.minY + (hasThumb ? center - name.0.size.height - 2 : top + 1), width: name.0.size.width, height: name.0.size.height)
        guard ChatLoomDrawnChrome.valid(nameFrame),
              chrome.element(.source("wpFileName", textNodeName(name, token: "fname:\(token)"), nameFrame, mode: "stretch")) else { return false }
        return ChatLoomDrawnRichMediaStatus.addFile(file, parameters: parameters, message: layout.parent, slot: "wp", rect: rect, top: top, id: "wpFile",
                                                    approximate: layout.approximateSynchronousValue, canSave: true, to: &chrome)
    }

    static func addMusic(_ file: TelegramMediaFile, parameters: ChatMediaMusicLayoutParameters, parent: Message, account: Account, rect: CGRect,
                         token: String, slot: String, id: String, to chrome: inout ChatLoomDrawnChrome) -> Bool {
        let cover = CGRect(x: rect.minX, y: rect.minY, width: 40, height: 40)
        guard chrome.element(ChatLoomDrawnGeneratedImages.element(id + ".placeholder", theme.icons.chatMusicPlaceholder, cover)) else { return false }
        let resource: TelegramMediaResource?
        if file.previewRepresentations.isEmpty {
            resource = file.mimeType.contains("ogg") ? nil : ExternalMusicAlbumArtResource(title: file.musicText.0, performer: file.musicText.1, isThumbnail: true)
        } else {
            resource = file.previewRepresentations.first?.resource
        }
        if let resource {
            let iconSize = CGSize(width: 40, height: 40)
            let arguments = TransformImageArguments(corners: ImageCorners(radius: 20), imageSize: iconSize, boundingSize: iconSize, intrinsicInsets: NSEdgeInsets())
            let previews = [TelegramMediaImageRepresentation(dimensions: PixelDimensions(iconSize), resource: resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)]
            let coverFile = TelegramMediaFile(fileId: MediaId(namespace: 0, id: Int64(bitPattern: UInt64(truncatingIfNeeded: resource.id.stringRepresentation.hashValue))), partialReference: nil, resource: file.resource, previewRepresentations: previews, videoThumbnails: [], immediateThumbnailData: nil, mimeType: file.mimeType, size: file.size, attributes: file.attributes, alternativeRepresentations: [])
            let reference = FileMediaReference.message(message: MessageReference(parent), media: coverFile)
            let name = ChatLoomDrawnWebpage.store("\(ChatLoomDrawnWebpage.imagePrefix)cover:\(token):\(resource.id.stringRepresentation)", .transform(signal: { scale in
                chatMessageImageFile(account: account, fileReference: reference, scale: scale)
            }, arguments: arguments))
            guard chrome.element(.source(id + ".cover", name, cover, mode: "stretch")) else { return false }
        }
        let center = floorToScreenPixels(System.backingScale, rect.height / 2.0)
        let nameLayout = parameters.nameLayout
        let durationLayout = parameters.durationLayout
        guard chrome.add(id + ".name", nameLayout, at: CGPoint(x: rect.minX + 50, y: rect.minY + center - nameLayout.layoutSize.height - 2)) != nil,
              chrome.add(id + ".duration", durationLayout, at: CGPoint(x: rect.minX + 50, y: rect.minY + center + 2)) != nil else { return false }
        return ChatLoomDrawnRichMediaStatus.addMusic(file, parameters: parameters, message: parent, slot: slot, cover: cover, id: id, to: &chrome)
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
            } else if let file = media as? TelegramMediaFile, !restricted, group.contentNode(for: index) == ChatInteractiveContentView.self,
                      file.isVideo || file.isAnimated, !file.isInstantVideo, parent.autoremoveAttribute == nil {
                chrome.anchor("webpage:media:\(index)", frame)
                guard addVideoStill(file, parameters: parameters, parent: previewParent(parent), context: layout.context,
                                    rect: frame, position: group.position(at: index), token: token, slot: "\(index)",
                                    player: parameters.autoplay ? "gvideo.\(token)~\(index)" : nil, to: &chrome) else { return false }
                continue
            } else {
                guard chrome.element(.media("wpGroupNode\(index)", kind: "wp", argument: "gnode.\(token)~\(index)", frame)) else { return false }
            }
            chrome.anchor("webpage:media:\(index)", frame)
        }
        return true
    }

}

final class ChatLoomDrawnWebpageMediaContainer: View {
    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }
}

final class ChatLoomDrawnWebpageLiveLayer: LoomHostedLayer {
    private static let live = NSHashTable<ChatLoomDrawnWebpageLiveLayer>.weakObjects()

    static var all: [ChatLoomDrawnWebpageLiveLayer] {
        live.allObjects
    }

    static func pointerMoved() {
        guard live.count != 0, TelegramUtilsHooks.shared.isLite(.video) else { return }
        for layer in live.allObjects where layer.visible { layer.updatePlayer() }
    }

    let layer: CALayer = SimpleLayer()
    private let kind: String
    private let token: String
    private let index: Int?
    private weak var shown: WPLayout?
    private weak var richItem: (any ChatLoomRichDocumentHost)?
    private var cornersOverride: ImageCorners?
    private weak var hostView: NSView?
    private var surface: MediaPlayerSurface?
    private var player: MediaPlayer?
    private var file: TelegramMediaFile?
    private var corners: ImageCorners?
    private var protected = false
    private var size: CGSize = .zero
    private var visible = false
    private(set) var isPlaying = false
    private let statusDisposable = MetaDisposable()
    private let playerStatusDisposable = MetaDisposable()
    private let fetchDisposable = MetaDisposable()

    init?(kind: String, token: String, item: ChatLoomWebpageHost) {
        let parts = token.split(separator: "~").map(String.init)
        guard kind == "live" || kind == "glive" || kind == "video" || kind == "gvideo", let layout = item.webpageLayout, let first = parts.first else { return nil }
        self.kind = kind
        self.token = first
        self.index = parts.count == 2 ? Int(parts[1]).flatMap { $0 >= 0 ? $0 : nil } : nil
        guard apply(layout) else { return nil }
        Self.live.add(self)
    }

    init?(richItem: any ChatLoomRichDocumentHost, index: Int, square: Bool) {
        self.kind = "rvideo"
        self.token = ""
        self.index = index
        self.richItem = richItem
        self.cornersOverride = ImageCorners(radius: square ? 0 : .cornerRadius)
        guard applyRich() else { return nil }
        Self.live.add(self)
    }

    deinit {
        statusDisposable.dispose()
        playerStatusDisposable.dispose()
        fetchDisposable.dispose()
        player?.pause()
    }

    var playsMedia: Bool { true }

    func hosted(in view: NSView?) {
        hostView = view
    }

    func setPlayable(_ playable: Bool) {
        visible = playable
        updatePlayer()
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        if let item = ChatLoomDrawnWebpage.trackedItem(token), let layout = item.webpageLayout, layout !== shown {
            _ = apply(layout)
        }
        self.size = size
        let bounds = CGRect(origin: .zero, size: size)
        if let surface, surface.bounds != bounds { surface.bounds = bounds }
        updatePlayer()
    }

    func placement(in view: NSView) -> (rect: CGRect, visible: CGRect)? {
        guard hostView === view, let root = view.layer, layer.superlayer != nil else { return nil }
        return (layer.convert(layer.bounds, to: root), view.visibleRect)
    }

    private func applyRich() -> Bool {
        guard let item = richItem, let index, let media = item.richDocumentLayout.allMedias().first(where: { $0.index == index }),
              let file = media.media as? TelegramMediaFile, file.isVideo || file.isAnimated,
              let (parent, parameters) = ChatLoomDrawnRichText.mediaConfig(item)(file, CGSize(width: 320, height: 320), index, false) else { return false }
        let automatic = item.richDocumentDownload.isDownloable(parent) && (!LockdownContentPolicy.restrictsAutomaticMedia || LockdownContentPolicy.trusts(parent))
        updateLive(file, parent: parent, context: item.context, parameters: parameters, position: nil, automatic: automatic)
        return true
    }

    private func apply(_ layout: WPLayout) -> Bool {
        shown = layout
        switch kind {
        case "live":
            guard let media = layout as? WPMediaLayout, let image = media.media as? TelegramMediaImage, let video = image.video else { return false }
            updateLive(video, parent: media.parent, context: media.context, parameters: media.parameters, position: nil)
            return true
        case "video":
            guard let media = layout as? WPMediaLayout, let video = media.media as? TelegramMediaFile, video.isVideo || video.isAnimated else { return false }
            let parent = ChatLoomDrawnWebpageMedia.previewParent(media.parent)
            let automatic = !LockdownContentPolicy.restrictsAutomaticMedia && (media.parameters?.automaticDownloadFunc(parent) ?? false)
            updateLive(video, parent: parent, context: media.context, parameters: media.parameters, position: nil, automatic: automatic,
                       webpage: media.parent.anyMedia as? TelegramMediaWebpage)
            return true
        case "gvideo":
            guard let article = layout as? WPArticleLayout, let group = article.groupLayout, let index, index < group.count,
                  index < article.parameters.count, let video = group.messages[index].media.first as? TelegramMediaFile, video.isVideo || video.isAnimated else { return false }
            let parent = ChatLoomDrawnWebpageMedia.previewParent(article.parent.withUpdatedGroupingKey(group.messages[index].groupingKey))
            let parameters = article.parameters[index]
            let automatic = !LockdownContentPolicy.restrictsAutomaticMedia && parameters.automaticDownloadFunc(parent)
            updateLive(video, parent: parent, context: article.context, parameters: parameters, position: group.position(at: index), automatic: automatic,
                       webpage: article.parent.anyMedia as? TelegramMediaWebpage)
            return true
        case "glive":
            guard let article = layout as? WPArticleLayout, let group = article.groupLayout, let index, index < group.count,
                  index < article.parameters.count, let image = group.messages[index].media.first as? TelegramMediaImage, let video = image.video else { return false }
            let parent = article.parent.withUpdatedGroupingKey(group.messages[index].groupingKey)
            let parameters = article.parameters[index]
            let automatic = !LockdownContentPolicy.restrictsAutomaticMedia && parameters.automaticDownloadFunc(parent)
            updateLive(video, parent: parent, context: article.context, parameters: parameters, position: group.position(at: index), automatic: automatic)
            return true
        default:
            return false
        }
    }

    private func updateLive(_ video: TelegramMediaFile, parent: Message, context: any AccountContextProtocol,
                            parameters: ChatMediaLayoutParameters?, position: LayoutPositionFlags?, automatic: Bool = false, webpage: TelegramMediaWebpage? = nil) {
        let corners = cornersOverride ?? ImageCorners.chatMedia(position, bubble: parameters?.bubbleCorners(), inner: .cornerRadius)
        let protected = parameters?.isProtected == true
        self.corners = corners
        self.protected = protected
        surface?.corners = corners
        surface?.preventsCapture = protected
        guard file?.fileId != video.fileId else {
            updatePlayer()
            return
        }
        file = video
        removePlayer()
        let reference: FileMediaReference
        if let webpage {
            reference = .webPage(webPage: WebpageReference(webpage), media: video)
            fetchDisposable.set(automatic ? freeMediaFileInteractiveFetched(context: context, fileReference: reference).start() : nil)
        } else {
            reference = .message(message: MessageReference(parent), media: video)
            fetchDisposable.set(automatic ? messageMediaFileInteractiveFetched(context: context, messageId: parent.id, messageReference: MessageReference(parent),
                                                                              file: video, userInitiated: false).start() : nil)
        }
        statusDisposable.set((chatMessageFileStatus(context: context, message: parent, file: video) |> deliverOnMainQueue).start(next: { [weak self] status in
            if case .Local = status {
                self?.makePlayer(reference, context: context)
            }
        }))
    }

    private func removePlayer() {
        playerStatusDisposable.set(nil)
        player?.pause()
        surface?.layer.removeFromSuperlayer()
        surface = nil
        player = nil
        isPlaying = false
    }

    private func makePlayer(_ reference: FileMediaReference, context: any AccountContextProtocol) {
        guard player == nil else { return }
        let file = reference.media
        let surface = MediaPlayerSurface()
        surface.preventsCapture = protected
        surface.corners = corners
        surface.setVideoLayerGravity(.resizeAspectFill)
        surface.layer.opacity = 0
        surface.bounds = CGRect(origin: .zero, size: size)
        let player = MediaPlayer(postbox: context.account.postbox, userLocation: reference.userLocation, userContentType: reference.userContentType, reference: reference.resourceReference(file.resource), streamable: file.isStreamable, video: true, preferSoftwareDecoding: false, enableSound: false, volume: 0.0, fetchAutomatically: false)
        player.setActionAtEnd(kind == "video" || kind == "gvideo" || kind == "rvideo" ? .loop(nil) : .stop)
        layer.addSublayer(surface.layer)
        player.attachPlayerSurface(surface)
        self.player = player
        self.surface = surface
        isPlaying = false
        playerStatusDisposable.set((player.status |> deliverOnMainQueue).start(next: { [weak self] status in
            switch status.status {
            case .playing:
                self?.showVideo()
            case .paused:
                self?.hideVideo(animated: true)
            case .buffering:
                break
            }
        }))
        updatePlayer()
    }

    private func showVideo() {
        guard let layer = surface?.layer, layer.opacity != 1 else { return }
        layer.opacity = 1
    }

    private func hideVideo(animated: Bool) {
        guard let layer = surface?.layer, layer.opacity != 0 else { return }
        layer.opacity = 0
        if animated {
            layer.animateAlpha(from: 1, to: 0, duration: 0.3)
        }
    }

    private var hovered: Bool {
        guard let view = hostView, let window = view.window, let root = view.layer, layer.superlayer != nil else { return false }
        let location = window.mouseLocationOutsideOfEventStream
        let point = view.convert(location, from: nil)
        guard view.visibleRect.contains(point), layer.convert(layer.bounds, to: root).contains(point),
              let hit = window.contentView?.hitTest(location) else { return false }
        return hit === view || hit.isDescendant(of: view)
    }

    private func updatePlayer() {
        guard let player else { return }
        var accept = visible
        if accept, TelegramUtilsHooks.shared.isLite(.video) {
            accept = hovered
        }
        if !accept {
            if isPlaying {
                isPlaying = false
                player.pause()
                hideVideo(animated: false)
            }
        } else if !isPlaying {
            isPlaying = true
            player.seek(timestamp: 0, play: true)
        }
    }
}

extension ChatLoomDrawnWebpageMedia {
    static func control(kind: String, token: String, item: ChatLoomWebpageHost, size: NSSize) -> LoomNativeControl? {
        switch kind {
        case "gnode":
            return ChatLoomDrawnWebpageMediaControl(kind: kind, token: token, item: item, size: size)
        case "model":
            guard let layout = item.webpageLayout as? WPMediaLayout, let file = layout.media as? TelegramMediaFile else { return nil }
            return ChatLoomDrawnRichMediaStatus.modelControl(file: file, message: layout.parent, parameters: layout.parameters, context: layout.context)
        default:
            return nil
        }
    }
}

final class ChatLoomDrawnWebpageMediaControl: LoomNativeControl {
    let kind: String
    let token: String
    let index: Int?
    private let hostedView: View
    weak var shown: WPLayout?
    private var node: ChatMediaContentView?

    var view: NSView { hostedView }

    private func apply(_ layout: WPLayout) -> Bool {
        shown = layout
        switch kind {
        case "gnode":
            guard let article = layout as? WPArticleLayout, let group = article.groupLayout, let index, index < group.count,
                  index < article.parameters.count, let media = group.messages[index].media.first else { return false }
            let type = group.contentNode(for: index)
            let frame = group.frame(at: index)
            let current: ChatMediaContentView
            if let node, node.isKind(of: type) {
                current = node
            } else {
                node?.removeFromSuperview()
                current = type.init(frame: NSRect(origin: .zero, size: frame.size))
                node = current
                hostedView.addSubview(current)
            }
            current.change(size: frame.size, animated: false)
            current.update(with: media, size: frame.size, context: article.context, parent: article.parent.withUpdatedGroupingKey(group.messages[index].groupingKey), loomHistory: article.historyModel, parameters: article.parameters[index], animated: false, positionFlags: group.position(at: index), approximateSynchronousValue: article.approximateSynchronousValue)
            current.frame = NSRect(origin: .zero, size: frame.size)
            return true
        default:
            return false
        }
    }

    deinit {
        node?.willRemove()
    }

    init?(kind: String, token: String, item: ChatLoomWebpageHost, size: NSSize) {
        let parts = token.split(separator: "~").map(String.init)
        guard let layout = item.webpageLayout, let first = parts.first else { return nil }
        self.kind = kind
        self.token = first
        self.index = parts.count == 2 ? Int(parts[1]).flatMap { $0 >= 0 ? $0 : nil } : nil
        guard kind == "gnode" else { return nil }
        self.hostedView = ChatLoomDrawnWebpageMediaContainer(frame: NSRect(origin: .zero, size: size))
        guard apply(layout) else { return nil }
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        guard let item = ChatLoomDrawnWebpage.trackedItem(token), let layout = item.webpageLayout else { return }
        if layout !== shown {
            _ = apply(layout)
        }
    }
}
