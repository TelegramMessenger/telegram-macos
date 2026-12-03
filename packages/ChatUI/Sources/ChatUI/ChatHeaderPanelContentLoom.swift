import Cocoa
import InputView
import LoomCore
import LoomUI
import MessageUtils
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils
import TGUIKit

enum ChatHeaderPanelContent {
    static func spans(_ text: NSAttributedString?, emojis: inout [String: TextInputTextCustomEmojiAttribute]) -> Value {
        guard let text, text.length > 0 else { return .list([]) }
        return ChatInputAccessoryLoomContent.spans(text, emojis: &emojis)
    }

    static func hex(_ color: NSColor) -> String {
        color.loomSRGBHex
    }
}

final class ChatHeaderPanelContentImages: LoomImageSource {
    let media = LoomMediaImages()
    private let fallback: LoomImageSource?
    private(set) var emojis: [String: TextInputTextCustomEmojiAttribute] = [:]
    weak var context: (any AccountContextProtocol)?

    init(fallback: LoomImageSource?, context: (any AccountContextProtocol)?) {
        self.fallback = fallback
        self.context = context
    }

    func register(emojis: [String: TextInputTextCustomEmojiAttribute]) {
        self.emojis.merge(emojis, uniquingKeysWith: { _, new in new })
    }

    func retain(emojis keys: Set<String>) {
        emojis = emojis.filter { keys.contains($0.key) }
    }

    func handles(_ name: String) -> Bool {
        name.hasPrefix(LoomMediaImages.prefix) || fallback?.handles(name) == true
    }

    func appliesTransforms(_ name: String) -> Bool {
        name.hasPrefix(LoomMediaImages.prefix) || fallback?.appliesTransforms(name) == true
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        if name.hasPrefix(LoomMediaImages.prefix) {
            return media.loadImage(name, size: size, scale: scale, update: update)
        }
        return fallback?.loadImage(name, size: size, scale: scale, update: update)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        if name.hasPrefix(LoomMediaImages.prefix) {
            return media.loadImage(name, size: size, scale: scale, options: options, update: update)
        }
        guard let fallback else { return nil }
        return fallback.appliesTransforms(name) ? fallback.loadImage(name, size: size, scale: scale, options: options, update: update) : fallback.loadImage(name, size: size, scale: scale, update: update)
    }

    func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
        if let emoji = emojis[id], let context {
            return ChatInputAccessoryEmoji(emoji: emoji, size: size, color: NSColor(cgColor: tint) ?? theme.colors.text, context: context)
        }
        return fallback?.inlineMedia(id, size: size, tint: tint)
    }
}

struct ChatPinnedParticlesLayout: Equatable {
    static let size = NSMakeSize(2, 30)

    let count: Int
    let selectedIndex: Int
    let itemHeight: CGFloat
    let listHeight: CGFloat
    let listY: CGFloat
    let dotY: CGFloat

    init(count: Int, selectedIndex: Int, size: NSSize = ChatPinnedParticlesLayout.size) {
        let count = max(1, count)
        var itemHeight: CGFloat = 12
        if count <= 3 {
            itemHeight = floor((size.height - (CGFloat(count - 1) * size.width)) / CGFloat(count))
        }
        let listHeight = itemHeight * CGFloat(count) + size.width * CGFloat(count - 1)
        let itemPos = floor((itemHeight * CGFloat(selectedIndex)) + (CGFloat(selectedIndex) * size.width))
        let maxDifference = -(listHeight - size.height)
        var pos: CGFloat = 0
        if count > 3 {
            let topDifference = itemPos + itemHeight - size.height
            pos = max(min(0, -topDifference - ((size.height - itemHeight) / 2)), maxDifference)
        }
        let selected: CGFloat
        if pos == 0 {
            selected = itemPos
        } else if pos == maxDifference {
            selected = size.height - itemHeight
        } else {
            selected = (size.height - itemHeight) / 2
        }
        self.count = count
        self.selectedIndex = selectedIndex
        self.itemHeight = itemHeight
        self.listHeight = listHeight
        self.listY = size.height - (pos + listHeight)
        self.dotY = size.height - (selected + itemHeight)
    }

    static func particle(_ itemSize: NSSize, color: NSColor) -> CGImage? {
        generateImage(itemSize, contextGenerator: { size, ctx in
            ctx.clear(CGRect(origin: .zero, size: size))
            ctx.round(size, itemSize.width / 2)
            ctx.setFillColor(color.cgColor)
            ctx.fill(CGRect(origin: .zero, size: size))
        })
    }

    static func list(_ count: Int, itemSize: NSSize, color: NSColor) -> CGImage? {
        guard let particle = particle(itemSize, color: color) else { return nil }
        return generateImage(NSMakeSize(itemSize.width, (itemSize.height * CGFloat(count)) + (itemSize.width * CGFloat(count - 1))), contextGenerator: { size, ctx in
            ctx.clear(CGRect(origin: .zero, size: size))
            var pos: CGPoint = .zero
            for _ in 0 ..< count {
                ctx.draw(particle, in: CGRect(origin: pos, size: itemSize))
                pos.y += itemSize.height + itemSize.width
            }
        })
    }
}

final class ChatPinnedParticlesContent {
    private struct Key: Equatable {
        let count: Int
        let itemHeight: CGFloat
        let color: String
    }

    private var key: Key?
    private var list: CGImage?
    private var dot: CGImage?
    private(set) var layout = ChatPinnedParticlesLayout(count: 1, selectedIndex: 0)
    private var animated = false
    var color: NSColor = theme.colors.text

    func update(count: Int, selectedIndex: Int, animated: Bool) {
        layout = ChatPinnedParticlesLayout(count: count, selectedIndex: selectedIndex)
        self.animated = animated
    }

    func record(_ images: ChatHeaderClusterImages?) -> Value {
        let layout = self.layout
        let key = Key(count: layout.count, itemHeight: layout.itemHeight, color: ChatHeaderPanelContent.hex(color))
        if self.key != key {
            let itemSize = NSMakeSize(ChatPinnedParticlesLayout.size.width, layout.itemHeight)
            list = ChatPinnedParticlesLayout.list(layout.count, itemSize: itemSize, color: color.withAlphaComponent(0.2))
            dot = ChatPinnedParticlesLayout.particle(itemSize, color: color)
            self.key = key
        }
        let names = images?.names([
            ChatHeaderClusterButton(id: "particles:list", image: list, label: "", value: ""),
            ChatHeaderClusterButton(id: "particles:dot", image: dot, label: "", value: ""),
        ]) ?? ["", ""]
        return .record(LoomRecord([
            "list": .string(names[0]),
            "listY": .double(Double(layout.listY)),
            "listH": .double(Double(layout.listHeight)),
            "dot": .string(names[1]),
            "dotY": .double(Double(layout.dotY)),
            "dotH": .double(Double(layout.itemHeight)),
            "duration": .double(animated ? 0.4 : 0),
        ]))
    }
}

enum ChatPinnedThumbLoom {
    struct Thumb {
        let key: String
        let item: LoomMediaImages.Item
        let round: Bool
        let fetch: Signal<Void, NoError>?
    }

    static func dimensions(_ media: Media) -> (CGSize, Bool)? {
        if let image = media as? TelegramMediaImage {
            return largestRepresentationForPhoto(image).map { ($0.dimensions.size, false) }
        } else if let file = media as? TelegramMediaFile {
            let round = file.isInstantVideo
            if let size = file.dimensions?.size {
                return (size, round)
            } else if let representation = largestImageRepresentation(file.previewRepresentations) {
                return (representation.dimensions.size, round)
            } else if file.isAnimatedSticker {
                return (NSMakeSize(30, 30), round)
            }
        }
        return nil
    }

    static func make(message: Message, media: Media, account: Account) -> Thumb? {
        guard let (dimensions, round) = ChatPinnedThumbLoom.dimensions(media) else { return nil }
        let spoilered = message.isMediaSpoilered
        let bounding = ChatPinnedLoomPreview.thumbSize
        let reference = MessageReference(message)
        let signal: ((CGFloat) -> Signal<ImageDataTransformation, NoError>)?
        var fetch: Signal<Void, NoError>?
        if let image = media as? TelegramMediaImage {
            let imageReference = ImageMediaReference.message(message: reference, media: image)
            signal = { scale in
                spoilered ? chatSecretPhoto(account: account, imageReference: imageReference, scale: scale) : chatMessagePhotoThumbnail(account: account, imageReference: imageReference, scale: scale, synchronousLoad: false)
            }
            fetch = chatMessagePhotoInteractiveFetched(account: account, imageReference: imageReference)
        } else if let file = media as? TelegramMediaFile {
            let fileReference = FileMediaReference.message(message: reference, media: file)
            if file.isVideo {
                signal = { scale in
                    spoilered ? chatSecretMessageVideo(account: account, fileReference: fileReference, scale: scale) : chatMessageVideoThumbnail(account: account, fileReference: fileReference, scale: scale, synchronousLoad: false)
                }
            } else if file.isAnimatedSticker {
                let fitted = dimensions.aspectFitted(bounding)
                signal = { scale in
                    chatMessageAnimatedSticker(postbox: account.postbox, file: fileReference, small: true, scale: scale, size: fitted, fetched: true, isVideo: file.isVideoSticker)
                }
            } else if file.isSticker {
                signal = { scale in
                    chatMessageSticker(postbox: account.postbox, file: fileReference, small: true, scale: scale, fetched: true)
                }
            } else if let representation = firstImageRepresentation(file.previewRepresentations) {
                let image = TelegramMediaImage(imageId: MediaId(namespace: 0, id: 0), representations: [representation], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
                let imageReference = ImageMediaReference.message(message: reference, media: image)
                signal = { scale in
                    spoilered ? chatSecretPhoto(account: account, imageReference: imageReference, scale: scale) : chatWebpageSnippetPhoto(account: account, imageReference: imageReference, scale: scale, small: true, synchronousLoad: true)
                }
            } else {
                signal = nil
            }
        } else {
            signal = nil
        }
        guard let signal else { return nil }
        let mediaKey = media.id.map { "\($0.namespace)_\($0.id)" } ?? "0"
        let key = "pinned.\(LoomMediaImages.key(message.id)).\(mediaKey).\(spoilered ? 1 : 0)"
        return Thumb(key: key, item: LoomMediaImages.Item(media: media, dimensions: dimensions, signal: signal), round: round, fetch: fetch)
    }
}

struct ChatPromoContentLayout {
    static let leftInset: CGFloat = 8
    static let rightInset: CGFloat = 6
    static let hostHeight: CGFloat = 36

    let header: TextViewLayout
    let message: TextViewLayout
    let width: CGFloat
    let height: CGFloat

    init(title: String, text: String, width: CGFloat) {
        let header = TextViewLayout(.initialize(string: title, color: theme.colors.link, font: .medium(.text)), maximumNumberOfLines: 1)
        let message = TextViewLayout(.initialize(string: text, color: theme.colors.text, font: .normal(.text)), maximumNumberOfLines: 1)
        let inner = width - ChatPromoContentLayout.leftInset - ChatPromoContentLayout.rightInset
        header.measure(width: inner)
        message.measure(width: inner)
        self.header = header
        self.message = message
        self.width = width
        self.height = max(38, header.layoutSize.height + message.layoutSize.height + 2 * 2)
    }

    var boxY: CGFloat {
        floorToScreenPixels(System.backingScale, (ChatPromoContentLayout.hostHeight - height) / 2)
    }

    static func line(height: CGFloat, color: NSColor) -> CGImage? {
        generateImage(NSMakeSize(3, max(1, height)), rotatedContext: { size, ctx in
            ctx.clear(CGRect(origin: .zero, size: size))
            ctx.setFillColor(color.cgColor)
            drawBlockQuoteLine(ctx: ctx, blockFrame: CGRect(origin: .zero, size: size), radius: 3, lineWidth: 3, tintColor: color, secondaryTintColor: nil, tertiaryTintColor: nil)
        })
    }
}

final class ChatPromoContent {
    private var lineKey: (CGFloat, String)?
    private var line: CGImage?
    private var emojis: [String: TextInputTextCustomEmojiAttribute] = [:]

    func record(title: String, text: String, width: CGFloat, images: ChatHeaderClusterImages?) -> Value {
        let layout = ChatPromoContentLayout(title: title, text: text, width: width)
        let main = theme.colors.accent
        let hex = ChatHeaderPanelContent.hex(main)
        if lineKey?.0 != layout.height || lineKey?.1 != hex {
            line = ChatPromoContentLayout.line(height: layout.height, color: main)
            lineKey = (layout.height, hex)
        }
        let lineName = images?.names([ChatHeaderClusterButton(id: "promo:line", image: line, label: "", value: "")]).first ?? ""
        let inner = max(0, width - ChatPromoContentLayout.leftInset - ChatPromoContentLayout.rightInset)
        return .record(LoomRecord([
            "drawn": .bool(true),
            "boxW": .double(Double(max(0, width))),
            "boxH": .double(Double(layout.height)),
            "boxY": .double(Double(layout.boxY)),
            "bg": .string(ChatHeaderPanelContent.hex(main.withAlphaComponent(0.1))),
            "line": .string(lineName),
            "header": ChatHeaderPanelContent.spans(layout.header.attributedString, emojis: &emojis),
            "headerX": .double(Double(ChatPromoContentLayout.leftInset)),
            "headerY": .double(2),
            "headerW": .double(Double(inner)),
            "message": ChatHeaderPanelContent.spans(layout.message.attributedString, emojis: &emojis),
            "messageX": .double(Double(ChatPromoContentLayout.leftInset)),
            "messageY": .double(Double(layout.header.layoutSize.height + 2)),
            "messageW": .double(Double(inner)),
        ]))
    }
}

enum ChatBotAdPhotoState: Equatable {
    case none
    case remote
    case fetching(Float)
    case local

    init(_ status: MediaResourceStatus) {
        switch status {
        case let .Fetching(_, progress), let .Paused(progress):
            self = .fetching(progress)
        case .Local:
            self = .local
        case .Remote:
            self = .remote
        }
    }

    var progress: String {
        switch self {
        case .remote: return "remote"
        case .fetching: return "fetching"
        case .none, .local: return ""
        }
    }

    var value: Double {
        if case let .fetching(progress) = self {
            return Double(progress)
        }
        return 0
    }
}

final class ChatBotAdContent {
    static let photoSize = NSMakeSize(40, 40)

    private var emojis: [String: TextInputTextCustomEmojiAttribute] = [:]
    private var textKey: ObjectIdentifier?
    private var textSpans: Value = .list([])
    private var photoKey: String?
    private(set) var photo: TelegramMediaImage?
    private(set) var state: ChatBotAdPhotoState = .none
    private var animatesState = false
    private let statusDisposable = MetaDisposable()
    private let fetchDisposable = MetaDisposable()
    var stateChanged: (() -> Void)?

    deinit {
        statusDisposable.dispose()
        fetchDisposable.dispose()
    }

    static func drawsPhoto(_ message: Message) -> TelegramMediaImage? {
        guard let image = message.media.first as? TelegramMediaImage, image.video == nil, !message.isMediaSpoilered, !message.containsSecretMedia else { return nil }
        return image
    }

    static func photoDimensions(_ image: TelegramMediaImage) -> CGSize {
        image.representationForDisplayAtSize(PixelDimensions(photoSize))?.dimensions.size ?? photoSize
    }

    func update(message: Message, images: ChatHeaderPanelContentImages?, account: Account) {
        guard let image = ChatBotAdContent.drawsPhoto(message) else {
            photo = nil
            photoKey = nil
            state = .none
            statusDisposable.set(nil)
            fetchDisposable.set(nil)
            return
        }
        let key = "botad.\(LoomMediaImages.key(message.id)).\(image.imageId.namespace)_\(image.imageId.id)"
        guard key != photoKey else { return }
        photoKey = key
        photo = image
        let reference = ImageMediaReference.message(message: MessageReference(message), media: image)
        images?.media.update([key: LoomMediaImages.Item(media: image, dimensions: ChatBotAdContent.photoDimensions(image), signal: { scale in
            chatMessagePhoto(account: account, imageReference: reference, scale: scale, synchronousLoad: false)
        })])
        fetchDisposable.set(chatMessagePhotoInteractiveFetched(account: account, imageReference: reference).start())
        var first = true
        statusDisposable.set((chatMessagePhotoStatus(account: account, photo: image) |> deliverOnMainQueue).start(next: { [weak self] status in
            guard let self else { return }
            let state = ChatBotAdPhotoState(status)
            self.animatesState = !first
            first = false
            guard state != self.state else { return }
            self.state = state
            self.stateChanged?()
        }))
    }

    func fetch(message: Message, account: Account) {
        guard let image = photo else { return }
        let reference = ImageMediaReference.message(message: MessageReference(message), media: image)
        switch state {
        case .remote:
            fetchDisposable.set(chatMessagePhotoInteractiveFetched(account: account, imageReference: reference).start())
        case .fetching:
            fetchDisposable.set(nil)
            chatMessagePhotoCancelInteractiveFetch(account: account, photo: image)
        case .none, .local:
            break
        }
    }

    func text(_ layout: TextViewLayout) -> Value {
        let id = ObjectIdentifier(layout.attributedString)
        if textKey != id {
            emojis.removeAll()
            textSpans = ChatHeaderPanelContent.spans(layout.attributedString, emojis: &emojis)
            textKey = id
        }
        return textSpans
    }

    var textEmojis: [String: TextInputTextCustomEmojiAttribute] {
        emojis
    }

    func fields(_ botAd: ChatHeaderState.BotAdMessage) -> [String: Value] {
        let fields: [String: Value] = [
            "drawn": .bool(true),
            "text": text(botAd.text),
            "textMax": .double(Double(max(botAd.text.layoutSize.width, botAd.text.constrainedWidth))),
            "textY": .double(Double(10 + botAd.adHeader.layoutSize.height + 4 + botAd.header.layoutSize.height + 4)),
            "photo": .string(photoKey.map(LoomMediaImages.name) ?? ""),
            "progress": .string(state.progress),
            "progressValue": .double(state.value),
            "progressAnimated": .bool(animatesState),
            "progressBg": .string(ChatHeaderPanelContent.hex(.blackTransparent)),
        ]
        return fields
    }
}
