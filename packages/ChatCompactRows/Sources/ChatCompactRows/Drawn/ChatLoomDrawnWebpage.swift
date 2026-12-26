import ChatMessageContent
import ChatCore
import InlineStickerLayer
import Foundation; import InputTextView
import LoomCore
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import PlatformServices; import Colors; import FoundationUtils

public enum ChatLoomDrawnWebpage {
    public static let imagePrefix = "chatwebpage:"
    public static let actionHeight: CGFloat = 36
    public static let buttonImageInset: CGFloat = 6
    public static let durationRadius: CGFloat = 4
    public static let durationInset: CGFloat = 10
    public static let registryLimit = 1024

    public enum Entry {
        case transform(signal: (CGFloat) -> Signal<ImageDataTransformation, NoError>, arguments: TransformImageArguments)
        case custom((CGSize, CGFloat, @escaping (LoomPixelImage?, Bool) -> Void) -> (() -> Void)?)
    }

    public enum LabelSource {
        case duration(LoomCoreTextBackend.LabelLayout)
        case textNode(LoomCoreTextBackend.LabelLayout)
    }

    public final class Label {
        let text: TelegramTextLayout
        let duration: Bool
        let source: LoomCoreTextBackend.Label

        init(_ source: LoomCoreTextBackend.Label, width: CGFloat, duration: Bool) {
            self.duration = duration
            self.source = source
            text = TelegramTextLayout(source, width: width, lineLimit: 1, alignment: duration ? .center : .leading, truncation: duration ? .end : .middle)
        }
    }

    private static let labels = ChatLoomDrawnCache<String, Label>(limit: 128)

    public static func store(_ name: String, _ source: LabelSource) -> Label {
        let layout: LoomCoreTextBackend.LabelLayout
        let duration: Bool
        switch source {
        case let .duration(value):
            layout = value
            duration = true
        case let .textNode(value):
            layout = value
            duration = false
        }
        let label = layout.label
        let key = "\(name)|\(duration)|\(label.string)|\(layout.size.width)|\(System.backingScale)"
        let cached = labels.value(key) { Label(label, width: layout.size.width, duration: duration) }
        if cached.source == label { return cached }
        return Label(label, width: layout.size.width, duration: duration)
    }

    private static let lock = NSLock()
    private static var entries: [String: Entry] = [:]
    private static let actionLayouts = ChatLoomDrawnCache<String, TelegramTextLayout>(limit: 64)
    private static let ivIcons = ChatLoomDrawnCache<String, LoomPixelImage>(limit: 16)
    private static let queue = Queue(name: "org.telegram.loom.webpage", qos: .userInitiated)

    public static func register(_ pipeline: LoomImagePipeline) {
        pipeline.register(imagePrefix, baking: { name, size, scale, _, deliver in
            guard let entry = ChatLoomDrawnWebpage.entry(name) else {
                deliver(nil, true)
                return nil
            }
            switch entry {
            case let .custom(load):
                return load(size, scale, deliver)
            case let .transform(signal, source):
                let arguments = TransformImageArguments(corners: source.corners, imageSize: source.imageSize, boundingSize: source.boundingSize, resizeMode: source.resizeMode,
                                                        emptyColor: source.emptyColor, scale: scale)
                let queue = ChatLoomDrawnWebpage.queue
                let disposable = (signal(scale) |> deliverOn(queue)).start(next: { data in
                    let render = {
                        let image = data.execute(arguments, data.data)?.makeImage()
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

    public static func entry(_ name: String) -> Entry? {
        lock.lock()
        defer { lock.unlock() }
        return entries[name]
    }

    public static func store(_ name: String, _ entry: Entry) -> String {
        lock.lock()
        defer { lock.unlock() }
        if entries.count >= registryLimit, entries[name] == nil { entries.removeAll(keepingCapacity: true) }
        entries[name] = entry
        return name
    }

    public static func messageToken(_ message: Message) -> String {
        ChatLoomVisualBubble.identity(message.id)
    }

    public static func argumentsToken(_ arguments: TransformImageArguments) -> String {
        let c = arguments.corners
        return "\(arguments.imageSize.width)x\(arguments.imageSize.height)_\(arguments.boundingSize.width)x\(arguments.boundingSize.height)_\(c.topLeft),\(c.topRight),\(c.bottomLeft),\(c.bottomRight)_\(arguments.resizeMode)_\(String(describing: arguments.emptyColor))"
    }

    public static func mediaToken(_ id: MediaId?) -> String? {
        id.map { "\($0.namespace)_\($0.id)" }
    }

    public static func actionLayout(_ text: String, color: PlatformColor, maxWidth: CGFloat = .greatestFiniteMagnitude) -> TelegramTextLayout {
        actionLayouts.value("\(text)|\(color.argb)|\(System.backingScale)|\(maxWidth)") {
            TelegramTextLayout(LoomCoreTextBackend.Label(text, font: .medium(.title), color: color.cgColor), width: maxWidth, lineLimit: 1, alignment: .center)
        }
    }

    public static func ivIcon(_ color: PlatformColor) -> LoomPixelImage? {
        ivIcons.value("\(color.argb)|\(System.backingScale)") { TelegramVectorIcons.named("Icon_ChatIV")?.precomposed(color) }
    }

    public struct ActionGeometry: Equatable {
        public let border: CGRect
        public let text: CGPoint
        public let icon: CGRect?
    }

    public static func actionGeometry(width: CGFloat, textSize: NSSize, iconSize: NSSize?) -> ActionGeometry {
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

    public static func imageOrigin(_ layout: WPLayout, size: NSSize) -> CGPoint {
        guard layout.textCutout == nil else {
            return CGPoint(x: layout.contentRect.width - size.width, y: layout.imageInsets.top)
        }
        return CGPoint(x: 0, y: layout.textLayout.map { $0.layoutSize.height + layout.imageInsets.top } ?? 0)
    }

    public static func auctionOrigin(_ layout: WPLayout) -> CGPoint {
        guard layout.textCutout == nil else {
            return CGPoint(x: 0, y: layout.imageInsets.top)
        }
        return CGPoint(x: 0, y: layout.textLayout.map { $0.layoutSize.height + layout.imageInsets.top } ?? 0)
    }

    public static func textY(_ layout: WPLayout) -> CGFloat {
        guard layout.isLeadingMedia, let text = layout.textLayout else { return 0 }
        return layout.contentRect.height - text.layoutSize.height - (layout.action_text != nil ? actionHeight : 0)
    }

    public static func addAction(_ text: String, layout: WPLayout, container: CGRect, to chrome: inout ChatLoomDrawnChrome) -> Bool {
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

}

public protocol ChatLoomWebpageHost: AnyObject {
    var webpageLayout: WPLayout? { get }
}

extension ChatLoomDrawnWebpage {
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

    public static var items: [String: WeakItem] = [:]
    private static let itemsLock = NSLock()

    public final class WeakItem {
        public weak var item: ChatLoomWebpageHost?
        public init(_ item: ChatLoomWebpageHost) { self.item = item }
    }

    public static func track(_ token: String, item: ChatLoomWebpageHost) {
        itemsLock.lock()
        if items.count >= registryLimit, items[token] == nil { items = items.filter { $0.value.item != nil } }
        items[token] = WeakItem(item)
        itemsLock.unlock()
    }

    public static func staticSticker(_ file: TelegramMediaFile, id: String, frame: CGRect, account: Account, small: Bool) -> ChatLoomDrawnElement {
        let dimensions = file.dimensions?.size.aspectFitted(frame.size) ?? frame.size
        let reference = stickerPackFileReference(file)
        let arguments = TransformImageArguments(corners: LoomImageOptions(), imageSize: dimensions, boundingSize: frame.size)
        let name = store("\(imagePrefix)sticker:\(file.resource.id.stringRepresentation):\(argumentsToken(arguments))", .transform(signal: { scale in
            chatMessageSticker(postbox: account.postbox, file: reference, small: small, scale: scale, fetched: true)
        }, arguments: arguments))
        return .source(id, name, frame, mode: "stretch")
    }

    public static func trackedItem(_ token: String) -> ChatLoomWebpageHost? {
        itemsLock.lock()
        defer { itemsLock.unlock() }
        return items[token]?.item
    }
}

final class ChatLoomDrawnWebpageEmojiLayer: LoomHostedArtwork {
    private let fileId: Int64
    private weak var context: (any AccountContextProtocol)?
    private var sticker: InlineStickerItemLayer?

    init(fileId: Int64, context: any AccountContextProtocol) {
        self.fileId = fileId
        self.context = context
        super.init()
    }

    override func arrange(_ element: Element, size: CGSize, scale: CGFloat, theme: LoomTheme) {
        guard size.width > 0, size.height > 0, sticker?.size != size, let context else { return }
        sticker?.removeFromSuperlayer()
        let sticker = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext,
                                             emoji: .init(fileId: fileId, file: nil, emoji: "⭐️"), size: size, playPolicy: .loop)
        sticker.superview = host
        layer.addSublayer(sticker)
        self.sticker = sticker
        sticker.isPlayable = isPlayable
    }

    override func hostChanged() { sticker?.superview = host }

    override func playbackChanged() {
        sticker?.isPlayable = isPlayable
    }
}
