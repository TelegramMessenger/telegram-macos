import Cocoa
import ChatCore
import TelegramMedia
import FoundationUtils
import LoomCore
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import InlineStickerLayer
import InputTextView
import TelegramCore
import TelegramTheme
import TelegramUtils
import LoomAppKit; import Colors
import UniqueGiftBackground

public enum ChatLoomDrawnWebpageMedia {
    public struct Placement {
        public let position: CGPoint
        public let size: CGFloat

        public init(_ position: CGPoint, _ size: CGFloat) {
            self.position = position
            self.size = size
        }
    }

    public static let placements: [Placement] = [
        Placement(CGPoint(x: 176.0, y: 13.0), 38.0),
        Placement(CGPoint(x: 51.0, y: 45.0), 58.0),
        Placement(CGPoint(x: 349.0, y: 36.0), 58.0),
        Placement(CGPoint(x: 132.0, y: 64.0), 46.0),
        Placement(CGPoint(x: 241.0, y: 64.0), 54.0),
        Placement(CGPoint(x: 68.0, y: 121.0), 44.0),
        Placement(CGPoint(x: 178.0, y: 122.0), 47.0),
        Placement(CGPoint(x: 315.0, y: 122.0), 47.0),
    ]

    public static let patternRenderSize = NSMakeSize(64, 64)
    public static let adSettingsWidth: CGFloat = 30
    public static let giftCornerRadius: CGFloat = 10
    public static let giftNodeOffset: CGFloat = -28

    private static let whatThisLayouts = ChatLoomDrawnCache<String, TelegramTextLayout>(limit: 16)
    private static let icons = ChatLoomDrawnCache<String, CGImage>(limit: 32)
    private static var giftSources: [ObjectIdentifier: UniqueGiftLoomImages] = [:]

    public static func patternFrame(_ placement: Placement, start: CGPoint) -> CGRect {
        let itemSize = CGSize(width: placement.size / 3.0, height: placement.size / 3.0)
        return CGRect(origin: CGPoint(x: start.x - placement.position.x / 3.0 - itemSize.width * 0.5, y: start.y + placement.position.y / 3.0 - itemSize.height * 0.5), size: itemSize)
    }

    public static func patternAlpha(_ placement: Placement) -> CGFloat {
        let fraction = min(1.0, max(0.0, abs(placement.position.x) / 400.0))
        return CGFloat(Float(0.3) * Float(1.0 - fraction))
    }

    public static func patternElements(_ id: String, fileId: Int64, start: CGPoint, color: NSColor, context: any AccountContextProtocol) -> [ChatLoomDrawnElement] {
        let name = patternName(fileId: fileId, color: color, context: context)
        return placements.enumerated().map { index, placement in
            var element = ChatLoomDrawnElement.source("\(id)\(index)", name, patternFrame(placement, start: start), mode: "stretch")
            element.alpha = patternAlpha(placement)
            element.overlay = true
            return element
        }
    }

    public static func isDefaultStatusPack(_ reference: StickerPackReference?) -> Bool {
        if case let .id(id, _) = reference, id == 773947703670341676 || id == 2964141614563343 {
            return true
        }
        return reference == .iconStatusEmoji
    }

    public static func patternName(fileId: Int64, color: NSColor, context: any AccountContextProtocol) -> String {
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

    public static func emojiImage(_ file: TelegramMediaFile, account: Account, size: NSSize, scale: CGFloat, textColor: NSColor, tint: NSColor? = nil) -> Signal<CGImage?, NoError> {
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
        let arguments = TransformImageArguments(corners: LoomImageOptions(), imageSize: aspectSize, boundingSize: size, emptyColor: fill.map { .fill($0) }, scale: scale)
        let data: Signal<ImageDataTransformation, NoError>
        if file.mimeType == "image/webp" {
            data = chatMessageSticker(postbox: account.postbox, file: reference, small: aspectSize.width <= 5, scale: scale, fetched: true)
        } else {
            data = chatMessageAnimatedSticker(postbox: account.postbox, file: reference, small: aspectSize.width <= 5, scale: scale, size: aspectSize, fetched: true, thumbAtFrame: 0, isVideo: file.fileName == "webm-preview" || file.isVideoSticker)
        }
        return data |> map { transformation in
            let context = transformation.execute(arguments, transformation.data)
            return context?.displayImage(content: true)
        }
    }

    public static func multiply(_ image: CGImage, _ color: NSColor) -> CGImage? {
        guard let rgb = color.usingColorSpace(.sRGB) else { return image }
        let width = image.width
        let height = image.height
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let drawn = context.makeImage()?.dataProvider?.data as Data?, drawn.count == width * height * 4 else { return nil }
        var pixels = [UInt8](drawn)
        let factors = [rgb.redComponent, rgb.greenComponent, rgb.blueComponent, rgb.alphaComponent].map { Float(max(0, min(1, $0))) }
        var table = [UInt8](repeating: 0, count: 1024)
        for channel in 0 ..< 4 {
            for value in 0 ..< 256 {
                table[channel * 256 + value] = UInt8((Float(value) * factors[channel]).rounded())
            }
        }
        for index in 0 ..< width * height * 4 {
            pixels[index] = table[(index & 3) << 8 | Int(pixels[index])]
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    public static func whatThisLayout(_ color: NSColor) -> TelegramTextLayout {
        whatThisLayouts.value("\(color.argb)|\(System.backingScale)") {
            TelegramTextLayout(LoomCoreTextBackend.Label(L.chat.adWhatThis, font: .normal(.small), color: color), alignment: .center)
        }
    }

    public static func icon(_ key: String, _ make: () -> CGImage?) -> CGImage? {
        icons.value(key, make)
    }

    public static func addWhatThis(_ layout: WPLayout, container: CGRect, textOrigin: CGPoint, to chrome: inout ChatLoomDrawnChrome) -> Bool {
        guard let ad = layout.parent.adAttribute, ad.canReport else { return true }
        guard let line = layout.textLayout?.lines.first else { return true }
        let color = layout.presentation.activity.main
        let text = whatThisLayout(color)
        let size = NSMakeSize(text.layoutSize.width + 6, text.layoutSize.height + 2)
        let rect = CGRect(x: container.minX + line.frame.maxX + 5, y: container.minY + textOrigin.y + 1, width: size.width, height: size.height)
        guard ChatLoomDrawnChrome.valid(rect),
              chrome.element(.rect("wpWhatThis", rect, color: color.withAlphaComponent(0.2), radius: rect.height / 2)) else { return false }
        guard chrome.add("wpw", text, at: rect.roundedCenter(text.layoutSize).origin) != nil else { return false }
        chrome.anchor("webpage:whatThis", rect)
        return true
    }

    public static func adSettingsFrame(isFragment: Bool, isBubbled: Bool, card: CGRect, content: CGRect, bubble: CGRect) -> CGRect {
        let webpage = card.offsetBy(dx: -content.minX, dy: -content.minY)
        var rect = NSMakeRect(webpage.maxX + content.minX + 10, content.minY + webpage.minY, adSettingsWidth, isFragment ? 69 : 30)
        if isBubbled {
            rect.origin.x += 10
            rect.origin.y = bubble.minY
        }
        return rect
    }

    public static func addAdSettings(isFragment: Bool, isBubbled: Bool, card: CGRect, to chrome: inout ChatLoomDrawnChrome) -> Bool {
        let rect = adSettingsFrame(isFragment: isFragment, isBubbled: isBubbled, card: card, content: chrome.content, bubble: chrome.frame)
        guard ChatLoomDrawnChrome.valid(rect),
              chrome.element(.rect("wpAdSettings", rect, color: theme.colors.background, radius: rect.width / 2)) else { return false }
        let gray = theme.colors.grayIcon
        let close: CGImage = TelegramThemeHooks.shared.image(.iconAdHide).precomposed(gray)
        let closeSize = close.backingSize
        let closeFrame = CGRect(x: rect.minX + (30 - closeSize.width) / 2, y: rect.minY + (30 - closeSize.height) / 2, width: closeSize.width, height: closeSize.height)
        guard chrome.element(ChatLoomDrawnGeneratedImages.element("wpAdClose", close, closeFrame)) else { return false }
        chrome.anchor("webpage:adHide", CGRect(x: rect.minX, y: rect.minY, width: 30, height: 30))
        if isFragment {
            let separator = CGRect(x: rect.minX + 6, y: rect.minY + 33, width: rect.width - 12, height: .borderSize)
            guard chrome.element(.rect("wpAdSeparator", separator, color: gray.withAlphaComponent(0.4))) else { return false }
            let more: CGImage = TelegramThemeHooks.shared.image(.iconAdMore).precomposed(gray)
            let moreSize = more.backingSize
            let moreFrame = CGRect(x: rect.minX + (30 - moreSize.width) / 2, y: rect.minY + 36 + (30 - moreSize.height) / 2, width: moreSize.width, height: moreSize.height)
            guard chrome.element(ChatLoomDrawnGeneratedImages.element("wpAdMore", more, moreFrame)) else { return false }
            chrome.anchor("webpage:adMore", CGRect(x: rect.minX, y: rect.minY + 36, width: 30, height: 30))
        }
        return true
    }

    public static func giftFrame(contentRect: NSRect, textFrame: NSRect) -> NSRect {
        let frame = contentRect.insetBy(dx: 0, dy: 35).offsetBy(dx: -8, dy: -2)
        let minY = max(frame.minY, textFrame.maxY + 6)
        return NSMakeRect(frame.minX, minY, frame.width, max(0, frame.maxY - minY))
    }

    public static func giftName(_ gift: StarGift.UniqueGift, centerY: CGFloat, context: any AccountContextProtocol) -> String? {
        giftName(gift, style: .item(giftCenterY: centerY, cornerRadius: giftCornerRadius), context: context)
    }

    public static func giftName(_ gift: StarGift.UniqueGift, style: UniqueGiftBackgroundStyle, context: any AccountContextProtocol) -> String? {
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

    public static let giftPressScale: CGFloat = ChatLoomDrawnRowChrome.buttonPressScale

    public static func giftElement(backdrop: (String, CGRect)?, media: CGRect, token: String, still: String? = nil) -> ChatLoomDrawnElement {
        let frame = backdrop.map { $0.1.union(media) } ?? media
        var element = still.map { ChatLoomDrawnElement.source("wpGift", $0, frame, mode: "stretch") }
            ?? ChatLoomDrawnElement.media("wpGift", kind: "wp", argument: "sticker.\(token)", frame)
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

    public static func gradientPoints(size: CGSize, rotation: Int32?) -> (start: CGPoint, end: CGPoint) {
        let angle = CGFloat(rotation ?? 0) * CGFloat.pi / 180.0
        let x = size.width * sin(angle) / size.height
        let y = cos(angle)
        let length = x * x + y * y
        let dx = x / length / 2.0
        let dy = y / length / 2.0
        return (CGPoint(x: 0.5 - dx, y: 0.5 - dy), CGPoint(x: 0.5 + dx, y: 0.5 + dy))
    }

    public static func wallpaperElement(_ id: String, colors: [NSColor], frame: CGRect, rotation: Int32? = nil) -> ChatLoomDrawnElement {
        var element = ChatLoomDrawnElement.rect(id, frame, color: .clear, radius: .cornerRadius)
        element.custom = "wpWall"
        element.extra = ["gc": .list(colors.map { .string(ChatLoomTextBubble.color($0.withAlphaComponent(1))) })]
        if colors.count <= 2, frame.width > 0, frame.height > 0 {
            let points = gradientPoints(size: frame.size, rotation: rotation)
            element.extra["gs"] = .list([ChatLoomDrawnRecord.number(points.start.x), ChatLoomDrawnRecord.number(1 - points.start.y)])
            element.extra["ge"] = .list([ChatLoomDrawnRecord.number(points.end.x), ChatLoomDrawnRecord.number(1 - points.end.y)])
        }
        return element
    }

    public static func shimmerElement(_ id: String, frame: CGRect) -> ChatLoomDrawnElement {
        var element = ChatLoomDrawnElement.rect(id, frame, color: theme.colors.grayForeground, radius: 4)
        element.custom = "wpShimmer"
        element.extra = ["sb": .string(ChatLoomTextBubble.color(ChatLoomDrawnPoll.shimmerBase)), "ss": .string(ChatLoomTextBubble.color(ChatLoomDrawnPoll.shimmerShine))]
        return element
    }

    public static func textNodeName(_ node: LoomCoreTextBackend.LabelLayout, token: String) -> ChatLoomDrawnWebpage.Label {
        let size = node.size
        return ChatLoomDrawnWebpage.store("\(ChatLoomDrawnWebpage.imagePrefix)node:\(token):\(size.width)x\(size.height)", .textNode(node))
    }

    public static func isSensitive(_ parent: Message, context: any AccountContextProtocol) -> Bool {
        parent.isSensitiveContent(platform: "ios", contentSettings: context.contentSettings) && !context.contentConfig.sensitiveContentEnabled
    }

    public static func isSpoilered(_ parent: Message, context: any AccountContextProtocol) -> Bool {
        parent.isMediaSpoilered || isSensitive(parent, context: context)
    }

    public enum Kind {
        case photo(TelegramMediaImage)
        case document(TelegramMediaFile, ChatFileLayoutParameters)
        case music(TelegramMediaFile, ChatMediaMusicLayoutParameters)
        case voice(TelegramMediaFile, ChatMediaVoiceLayoutParameters)
        case hiddenVideo(TelegramMediaFile)
        case stillVideo(TelegramMediaFile, ChatMediaLayoutParameters)
        case roundVideo(TelegramMediaFile, ChatMediaLayoutParameters)
        case sticker(TelegramMediaFile)
        case liveSticker(TelegramMediaFile)
    }

    public static let liveBadgeOrigin = CGPoint(x: 8, y: 8)
    public static let sensitiveHeight: CGFloat = 30
    public static let countInset: CGFloat = 10
    public static let countMaxWidth: CGFloat = 40
    public static let voiceLeftInset: CGFloat = 50
    public static let voiceWaveformHeight: CGFloat = 20
    private static let sensitiveLayouts = ChatLoomDrawnCache<String, TelegramTextLayout>(limit: 8)
    private static let countLayouts = ChatLoomDrawnCache<String, TelegramTextLayout>(limit: 32)

    public static func sensitiveLayout() -> TelegramTextLayout {
        sensitiveLayouts.value("\(L.chat.sensitiveContent)|\(System.backingScale)") {
            TelegramTextLayout(LoomCoreTextBackend.Label(L.chat.sensitiveContent, font: .medium(.text), color: NSColor.white))
        }
    }

    public static func sensitiveIcon() -> CGImage? {
        TelegramThemeHooks.shared.image(.iconMediaSensitiveContent).precomposed(.white)
    }

    public struct SensitivePill: Equatable {
        public let frame: CGRect
        public let icon: CGRect
        public let text: CGPoint
    }

    public static func sensitivePill(in size: NSSize, textSize: NSSize, iconSize: NSSize) -> SensitivePill {
        let width = textSize.width + 25 + iconSize.width
        let frame = CGRect(x: round((size.width - width) / 2), y: round((size.height - sensitiveHeight) / 2), width: width, height: sensitiveHeight)
        let icon = CGRect(x: 10, y: round((sensitiveHeight - iconSize.height) / 2), width: iconSize.width, height: iconSize.height)
        return SensitivePill(frame: frame, icon: icon, text: CGPoint(x: icon.maxX + 5, y: round((sensitiveHeight - textSize.height) / 2)))
    }

    public static func spoilerElement(_ id: String, frame: CGRect, corners: LoomImageOptions, pill: SensitivePill?, icon: CGImage?) -> ChatLoomDrawnElement {
        var element = ChatLoomDrawnElement.rect(id, frame, color: .clear)
        element.corners = .init(corners.topLeft, corners.topRight, corners.bottomLeft, corners.bottomRight)
        element.continuous = false
        element.custom = "wpSpoiler"
        let pillFrame = pill?.frame ?? .zero
        let iconFrame = pill?.icon ?? .zero
        element.extra = [
            "ru": .double(Double(corners.topLeft)),
            "pw": .double(Double(pillFrame.width)), "ph": .double(Double(pillFrame.height)),
            "px": .double(Double(pillFrame.minX)), "py": .double(Double(pillFrame.minY)),
            "pn": .string(pill == nil ? "" : icon.map(ChatLoomDrawnGeneratedImages.name) ?? ""),
            "pix": .double(Double(iconFrame.minX)), "piy": .double(Double(iconFrame.minY)),
            "piw": .double(Double(iconFrame.width)), "pih": .double(Double(iconFrame.height))
        ]
        return element
    }

    public static func addSpoiler(rect: CGRect, corners: LoomImageOptions, sensitive: Bool, id: String = "wpSpoiler",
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

    public static func hiddenPreviewName(_ image: TelegramMediaImage, parent: Message, account: Account, size: NSSize, corners: LoomImageOptions, token: String) -> String? {
        guard let imageToken = ChatLoomDrawnWebpage.mediaToken(image.imageId) else { return nil }
        let arguments = TransformImageArguments(corners: corners, imageSize: size, boundingSize: size)
        let reference = ImageMediaReference.message(message: MessageReference(parent), media: image)
        return ChatLoomDrawnWebpage.store("\(ChatLoomDrawnWebpage.imagePrefix)ink:\(token):\(imageToken):\(ChatLoomDrawnWebpage.argumentsToken(arguments))", .transform(signal: { scale in
            chatSecretPhoto(account: account, imageReference: reference, scale: scale)
        }, arguments: arguments))
    }

    public static func countLayout(_ text: String) -> TelegramTextLayout {
        countLayouts.value("\(text)|\(System.backingScale)") {
            TelegramTextLayout(LoomCoreTextBackend.Label(text, font: .normal(10.0), color: .white), width: countMaxWidth, lineLimit: 1).selectable(alwaysStaticItems: true)
        }
    }

    public struct CountAccessory: Equatable {
        public let frame: CGRect
        public let text: CGPoint
    }

    public static func countAccessory(imageSize: NSSize, textSize: NSSize, scale: CGFloat) -> CountAccessory {
        let size = NSMakeSize(min(textSize.width + 12, countMaxWidth), textSize.height + 6)
        let frame = CGRect(x: imageSize.width - size.width - countInset, y: countInset, width: size.width, height: size.height)
        let y = round((size.height - textSize.height) / 2) + (scale == 2 ? 0.5 : 1)
        return CountAccessory(frame: frame, text: CGPoint(x: 6, y: y))
    }

    public static func addCount(_ count: Int, image rect: CGRect, to chrome: inout ChatLoomDrawnChrome) -> Bool {
        let text = countLayout(L.chat.webpageMediaCount1(1, count))
        let accessory = countAccessory(imageSize: rect.size, textSize: text.layoutSize, scale: System.backingScale)
        let frame = accessory.frame.offsetBy(dx: rect.minX, dy: rect.minY)
        var element = ChatLoomDrawnElement.rect("wpCount", frame, color: .blackTransparent, radius: frame.height / 2)
        if theme.shouldBlurService, !TelegramUtilsHooks.shared.isLite(.blur) {
            element.color = .clear
            element.material = theme.blurServiceColor
        }
        guard chrome.element(element),
              chrome.add("wpcount", text, at: CGPoint(x: frame.minX + accessory.text.x, y: frame.minY + accessory.text.y)) != nil else { return false }
        return true
    }

    public static func waveformPeaks(_ waveform: AudioWaveform?, width: CGFloat) -> [CGFloat]? {
        guard let waveform else { return nil }
        let (peaks, inverse) = ChatLoomDrawnAudioImages.waveformSamples(waveform, width: width)
        return peaks.map { CGFloat($0) * inverse }
    }

    public static func voiceWaveformFrame(_ parameters: ChatMediaVoiceLayoutParameters) -> CGRect {
        let center = floorToScreenPixels(System.backingScale, 40 / 2.0)
        return CGRect(x: voiceLeftInset, y: center - voiceWaveformHeight - 2, width: parameters.waveformWidth, height: voiceWaveformHeight)
    }

    public static func addVoice(_ file: TelegramMediaFile, parameters: ChatMediaVoiceLayoutParameters, layout: WPLayout, rect: CGRect, token _: String, to chrome: inout ChatLoomDrawnChrome) -> Bool {
        guard ChatLoomDrawnRichMediaStatus.addVoice(file, parameters: parameters, message: layout.parent, slot: "wp", rect: rect, id: "wpVoice", to: &chrome) else { return false }
        chrome.anchor("webpage:media", rect)
        return true
    }

    public static func modelTop(_ parameters: ChatFileLayoutParameters, file: TelegramMediaFile, height: CGFloat) -> CGFloat {
        guard parameters.hasModelPreview, ChatModelPreviewHooks.shared != nil else { return 0 }
        return max(0, height - (file.previewRepresentations.isEmpty ? 40 : 70))
    }

    public static func photoArguments(_ image: TelegramMediaImage, size: NSSize, parameters: ChatMediaLayoutParameters?, positionFlags: CACornerMask?, grouped: Bool) -> TransformImageArguments {
        let corners = LoomImageOptions.chatMedia(positionFlags, bubble: parameters?.bubbleCorners(), inner: .cornerRadius)
        let dimensions = image.representationForDisplayAtSize(PixelDimensions(size))?.dimensions.size ?? size
        let blurBackground = !grouped && parameters?.fillContent != true
        return previewArguments(dimensions, in: size, corners: corners, blur: blurBackground)
    }

    static func previewArguments(_ dimensions: CGSize, in size: CGSize, corners: LoomImageOptions, blur: Bool) -> TransformImageArguments {
        TransformImageArguments(corners: corners, imageSize: blur ? dimensions.aspectFitted(size) : dimensions.aspectFilled(size),
                                boundingSize: size, resizeMode: blur ? .blurBackground : .none)
    }

    public static func addPhoto(_ image: TelegramMediaImage, parent: Message, account: Account, rect: CGRect, arguments: TransformImageArguments, id: String, token: String,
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

    public static func addLivePhoto(_ image: TelegramMediaImage, rect: CGRect, arguments: TransformImageArguments,
                             id: String, media: String, to chrome: inout ChatLoomDrawnChrome) -> Bool {
        guard image.video != nil, ChatLoomDrawnChrome.valid(rect) else { return true }
        let dimensions = image.representationForDisplayAtSize(PixelDimensions(rect.size))?.dimensions.size ?? rect.size
        let size = arguments.resizeMode == .blurBackground ? dimensions.aspectFitted(rect.size) : rect.size
        let scale = System.backingScale
        let frame = CGRect(x: rect.minX + floorToScreenPixels(scale, (rect.width - size.width) / 2),
                           y: rect.minY + floorToScreenPixels(scale, (rect.height - size.height) / 2), width: size.width, height: size.height)
        let badge = theme.icons[.livePhotoBadge]
        let badgeFrame = CGRect(origin: CGPoint(x: rect.minX + liveBadgeOrigin.x, y: rect.minY + liveBadgeOrigin.y), size: badge.backingSize)
        return chrome.element(.media(id, kind: "wp", argument: media, frame))
            && chrome.element(ChatLoomDrawnGeneratedImages.element(id + "Badge", badge, badgeFrame))
    }

    public static func fetchesFullPhoto(_ image: TelegramMediaImage, parent: Message, parameters: ChatMediaLayoutParameters?, hidden: Bool) -> Bool {
        guard !hidden, let parameters, !image.isLocalResource else { return false }
        if LockdownContentPolicy.restrictsAutomaticMedia, !LockdownContentPolicy.trusts(parent) { return false }
        return parameters.automaticDownloadFunc(parent)
    }

    public static func previewParent(_ parent: Message) -> Message {
        ChatLoomDrawnRichActions.isPending(parent) ? parent.withUpdatedFlags(parent.flags.subtracting([.Unsent, .Sending])) : parent
    }

    public static func addVideoStill(_ file: TelegramMediaFile, parameters: ChatMediaLayoutParameters, parent: Message, context: any AccountContextProtocol,
                              rect: CGRect, position: CACornerMask?, token: String, slot: String, player: String? = nil,
                              opensInViewer: Bool = false, to chrome: inout ChatLoomDrawnChrome) -> Bool {
        guard let item = chrome.rowItem else { return false }
        let id = "wpVideoStill." + slot
        let grouped = position != nil
        let blur = !grouped && parameters.fillContent != true
        let corners = LoomImageOptions.chatMedia(position, bubble: parameters.bubbleCorners(), inner: .cornerRadius)
        let size = rect.size
        let dimensions = file.videoCover?.representationForDisplayAtSize(PixelDimensions(size))?.dimensions.size ?? file.dimensions?.size ?? size
        let arguments = previewArguments(dimensions, in: size, corners: corners, blur: blur)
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
        let snapshot = ChatLoomDrawnRichStatus.snapshot("video:\(ChatLoomDrawnWebpage.messageToken(parent)):\(slot):\(resourceKey)",
                                                      item: item, updatesVideoProgress: true) {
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
        let display = ChatLoomVisualBubble.Status(streamable || opensInViewer ? .Local : status, status)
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
            guard let badge = ChatLoomVisualBubble.accessory(file: file, parent: parent, status: status, width: rect.width - 10,
                                                              controls: streamable && !hls, compact: grouped || file.isAnimated || rect.width < 200 || hls) else { return false }
            let frame = badge.frame.offsetBy(dx: rect.minX, dy: rect.minY)
            var overlay = ChatLoomDrawnElement.rect(id + ".badge", frame, color: .clear)
            overlay.custom = "wpVideoAccessory"
            overlay.extra["badge"] = badge.value(at: frame, downloadName: badge.download.map { ChatLoomDrawnGeneratedImages.name($0.image) })
            let textOrigin = CGPoint(x: frame.minX + badge.textOrigin.x, y: frame.minY + badge.textOrigin.y)
            guard chrome.element(overlay), chrome.add(id + ".duration", badge.text, at: textOrigin, updatesImmediately: true) != nil else { return false }
            if let control = badge.downloadFrame ?? badge.ring {
                chrome.anchor("webpage:videoTransfer:\(slot)", control.offsetBy(dx: frame.minX, dy: frame.minY))
            }
        }
        return true
    }

    public static func addMusic(_ file: TelegramMediaFile, parameters: ChatMediaMusicLayoutParameters, parent: Message, account: Account, rect: CGRect,
                         token: String, slot: String, id: String, to chrome: inout ChatLoomDrawnChrome) -> Bool {
        let cover = CGRect(x: rect.minX, y: rect.minY, width: 40, height: 40)
        guard chrome.element(ChatLoomDrawnGeneratedImages.element(id + ".placeholder", theme.icons[.chatMusicPlaceholder], cover)) else { return false }
        let coverId = { (resource: TelegramMediaResource) in Int64(bitPattern: UInt64(truncatingIfNeeded: resource.id.stringRepresentation.hashValue)) }
        if let artwork = ChatLoomDrawnAudioImages.coverFile(file, id: coverId) {
            let iconSize = CGSize(width: 40, height: 40)
            let arguments = TransformImageArguments(corners: LoomImageOptions(radius: 20), imageSize: iconSize, boundingSize: iconSize)
            let reference = FileMediaReference.message(message: MessageReference(parent), media: artwork.file)
            let name = ChatLoomDrawnWebpage.store("\(ChatLoomDrawnWebpage.imagePrefix)cover:\(token):\(artwork.resource.id.stringRepresentation)", .transform(signal: { scale in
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
}

final class ChatLoomDrawnWebpageLiveLayer: LoomHostedLayer {
    private static let live = NSHashTable<ChatLoomDrawnWebpageLiveLayer>.weakObjects()

    static func pointerMoved() {
        guard live.count != 0, TelegramUtilsHooks.shared.isLite(.video) else { return }
        for layer in live.allObjects where layer.visible { layer.updatePlayer() }
    }

    let layer: CALayer = SimpleLayer()
    private let kind: String
    private let token: String
    private let index: Int?
    private weak var shown: WPLayout?
    private var cornersOverride: LoomImageOptions?
    private var round = false
    private weak var hostView: NSView?
    private var surface: MediaPlayerSurface?
    private var player: MediaPlayer?
    private var file: TelegramMediaFile?
    private var corners: LoomImageOptions?
    private var protected = false
    private var size: CGSize = .zero
    private var visible = false
    private(set) var isPlaying = false
    private let statusDisposable = MetaDisposable()
    private let playerStatusDisposable = MetaDisposable()
    private let fetchDisposable = MetaDisposable()

    init?(kind: String, token: String, item: ChatLoomWebpageHost) {
        let parts = token.split(separator: "~").map(String.init)
        guard kind == "live" || kind == "glive" || kind == "video" || kind == "gvideo" || kind == "round", let layout = item.webpageLayout, let first = parts.first else { return nil }
        self.kind = kind
        self.token = first
        self.index = parts.count == 2 ? Int(parts[1]).flatMap { $0 >= 0 ? $0 : nil } : nil
        self.round = kind == "round"
        guard apply(layout) else { return nil }
        Self.live.add(self)
    }

    init?(richItem item: any ChatDrawnRichDocumentRow, index: Int, square: Bool, round: Bool = false) {
        self.kind = "rvideo"
        self.token = ""
        self.index = index
        self.round = round
        self.cornersOverride = LoomImageOptions(radius: square ? 0 : .cornerRadius)
        guard let media = item.richMedia(index),
              let file = media.media as? TelegramMediaFile, file.isVideo || file.isAnimated,
              let (parent, parameters) = ChatDrawnRowsHooks.shared.richDocumentMediaConfig(item)(file, CGSize(width: 320, height: 320), index, false) else { return nil }
        let automatic = item.richDocumentDownload.isDownloable(parent) && (!LockdownContentPolicy.restrictsAutomaticMedia || LockdownContentPolicy.trusts(parent))
        updateLive(file, parent: parent, context: item.context, parameters: parameters, position: nil, automatic: automatic)
        Self.live.add(self)
    }

    init(standalone video: TelegramMediaFile, context: any AccountContextProtocol, corners: LoomImageOptions) {
        self.kind = "svideo"
        self.token = ""
        self.index = nil
        self.cornersOverride = corners
        self.corners = corners
        file = video
        let reference = FileMediaReference.standalone(media: video)
        fetchDisposable.set(freeMediaFileInteractiveFetched(context: context, fileReference: reference).start())
        statusDisposable.set((context.account.postbox.mediaBox.resourceStatus(video.resource) |> deliverOnMainQueue).start(next: { [weak self] status in
            if case .Local = status {
                self?.makePlayer(reference, context: context)
            }
        }))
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
        if round {
            let circle = LoomImageOptions(radius: size.width / 2)
            cornersOverride = circle
            corners = circle
            surface?.corners = circle
        }
        let bounds = CGRect(origin: .zero, size: size)
        if let surface, surface.bounds != bounds { surface.bounds = bounds }
        updatePlayer()
    }

    private func apply(_ layout: WPLayout) -> Bool {
        shown = layout
        guard let live = ChatDrawnRowsHooks.shared.webpageLiveVideo(layout, kind, index) else { return false }
        updateLive(live.video, parent: live.parent, context: live.context, parameters: live.parameters, position: live.position, automatic: live.automatic, webpage: live.webpage)
        return true
    }

    private func updateLive(_ video: TelegramMediaFile, parent: Message, context: any AccountContextProtocol,
                            parameters: ChatMediaLayoutParameters?, position: CACornerMask?, automatic: Bool = false, webpage: TelegramMediaWebpage? = nil) {
        let corners = cornersOverride ?? LoomImageOptions.chatMedia(position, bubble: parameters?.bubbleCorners(), inner: .cornerRadius)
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
        player.actionAtEnd = kind == "video" || kind == "gvideo" || kind == "rvideo" || kind == "svideo" || kind == "round" ? .loop(nil) : .stop
        layer.addSublayer(surface.layer)
        player.attachPlayerSurface(surface)
        self.player = player
        self.surface = surface
        isPlaying = false
        playerStatusDisposable.set((player.status |> deliverOnMainQueue).start(next: { [weak self] status in
            self?.surface?.applyPlaybackVisibility(status.status)
        }))
        updatePlayer()
    }

    private func updatePlayer() {
        guard let player else { return }
        var accept = visible
        if accept, TelegramUtilsHooks.shared.isLite(.video) {
            accept = layer.containsVisiblePointer(in: hostView)
        }
        if !accept {
            if isPlaying {
                isPlaying = false
                player.pause()
                surface?.setPlaybackVisible(false)
            }
        } else if !isPlaying {
            isPlaying = true
            player.seek(timestamp: 0, play: true)
        }
    }
}
