import Foundation
import ChatHistoryModel
import TelegramMedia
import NeuralActivityViews
import InlineStickerLayer
import InputView
import LoomCore
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramTheme
import TelegramCore
import PlatformServices; import FoundationUtils; import Colors

final class ChatPinnedGlyphLayer: LoomLayerProvider {
    let nativeContent: LoomHostLayer = SimpleLayer()
    let playsMedia = true
    private weak var item: ReplyLayerBinding?
    private weak var view: PlatformHost?
    private let header: Bool
    private let glyphs = TelegramTextLayer()
    private var stickers: [InlineStickerItemLayer.Key: InlineStickerItemLayer] = [:]
    private var visible = false
    private var revision: Double?
    private var measuredWidth: CGFloat?

    init(item: ReplyLayerBinding, header: Bool) {
        self.item = item
        self.header = header
        glyphs.anchorPoint = .zero
        glyphs.position = CGPoint(x: -2, y: -3)
        layer.addSublayer(glyphs)
    }

    func attached(to view: LoomHost?) {
        self.view = view as? PlatformHost
        for sticker in stickers.values { sticker.superview = view as? PlatformHost }
        updatePlayback()
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme _: LoomTheme) {
        guard let node = item?.node else { return }
        let measured = header ? node.measuredHistoryHeader : node.measuredHistoryMessage
        if glyphs.contentsScale != scale {
            glyphs.contentsScale = scale
            glyphs.setNeedsDisplay()
        }
        guard revision != element.style.value || measuredWidth != measured?.constrainedWidth else { return }
        revision = element.style.value
        measuredWidth = measured?.constrainedWidth
        let layout = measured?.layout
        glyphs.update(layout)
        glyphs.bounds = CGRect(origin: .zero, size: layout?.size ?? .zero).insetBy(dx: -2, dy: -3)
        let color = layout.flatMap { $0.ink(at: $0.label.length - 1) } ?? theme.colors.text
        var updated: [InlineStickerItemLayer.Key: InlineStickerItemLayer] = [:]
        for (index, embedded) in (layout?.embeddedItems ?? []).enumerated() {
            guard let item = embedded.value as? InlineStickerItem, case let .attribute(emoji) = item.source else { continue }
            let key = InlineStickerItemLayer.Key(id: emoji.fileId, index: index, color: color)
            let layer: InlineStickerItemLayer
            if let current = stickers[key], current.frame.size == embedded.rect.size {
                layer = current
            } else {
                layer = InlineStickerItemLayer(account: node.context.account, inlinePacksContext: node.context.inlinePacksContext,
                                               emoji: emoji, size: embedded.rect.size, textColor: color)
                layer.superview = view as? PlatformHost
                self.layer.addSublayer(layer)
            }
            layer.frame = embedded.rect
            updated[key] = layer
        }
        for (key, previous) in stickers where updated[key] !== previous {
            previous.isPlayable = false
            previous.removeFromSuperlayer()
        }
        stickers = updated
        updatePlayback()
    }

    func setPlayable(_ playable: Bool) {
        visible = playable
        updatePlayback()
    }

    private func updatePlayback() {
        let playable = visible && view?.hostWindow?.isKeyWindow == true && item?.node.context.isLite(.emoji) == false
        for sticker in stickers.values { sticker.isPlayable = playable }
    }
}

final class ChatPinnedReplyThumbnailLayer: LoomLayerProvider {
    private let image = LoomImageLoad()
    private let fetch = MetaDisposable()
    private weak var item: ReplyLayerBinding?
    private weak var message: Message?
    private var scale: CGFloat = 0

    var nativeContent: LoomHostLayer { image.layer }

    init(item: ReplyLayerBinding) {
        self.item = item
    }

    deinit { fetch.dispose() }

    func attached(to view: LoomHost?) {
        image.didDisplay = { [weak host = view] image in if let host { LoomScopedImageCache.noteDisplayed(image, in: host) } }
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme _: LoomTheme) {
        guard let node = item?.node, let message = node.replyMessage,
              self.message !== message || self.scale != scale else { return }
        self.message = message
        self.scale = scale
        guard let thumbnail = node.thumbnail(scale: scale) else {
            image.clear()
            fetch.set(nil)
            return
        }
        image.display(thumbnail.signal, arguments: thumbnail.arguments, cached: thumbnail.cached(scale: System.backingScale), clear: false, animate: true, cacheImage: { thumbnail.cache($0, scale: System.backingScale) })
        fetch.set(thumbnail.fetch?())
        image.layer.cornerRadius = (node.updatedMedia as? TelegramMediaFile)?.isInstantVideo == true ? 15 : 0
    }
}

final class ActivitySurfaceHost: LoomLayerProvider {
    private let surface = ChatNeuralActivitySurface()
    private weak var root: LoomView?
    let playbackVisibleAncestorID: String?
    let playsMedia = true
    var nativeContent: LoomHostLayer { surface.layer }

    init(_ root: LoomView?, ancestor: String) {
        self.root = root
        playbackVisibleAncestorID = ancestor
    }

    func setPlayable(_ playable: Bool) { surface.setPlaying(playable, in: root?.window) }
    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        surface.update(size: size, scale: scale, tint: theme.color(element.style.foreground, default: "text"), space: space)
    }
}

final class ReplyLayerBinding {
    let slot: Int
    private(set) var node: ReplyModel
    private let ready = MetaDisposable(), fetch = MetaDisposable()
    private var revision = 0
    private var fields = LoomRecord()
    private var emojis: [String: TextInputTextCustomEmojiAttribute] = [:]
    private var thumbnail: String?
    private weak var images: ChatHeaderPanelContentImages?

    init(_ slot: Int, node: ReplyModel, images: ChatHeaderPanelContentImages) {
        self.slot = slot
        self.node = node
        self.images = images
    }

    deinit {
        ready.dispose()
        fetch.dispose()
        if let thumbnail { images?.media.remove([thumbnail]) }
    }

    func bind(_ model: ReplyModel, changed: @escaping () -> Void) {
        ready.set(nil)
        node = model
        refresh()
        if model.replyMessage == nil {
            ready.set((model.nodeReady.get() |> deliverOnMainQueue).start(next: { [weak self, weak model] _ in
                guard let self, self.node === model else { return }
                self.refresh()
                changed()
            }))
        }
    }

    private func refresh() {
        revision += 1
        emojis.removeAll()
        let heading = node.headerSpans?.displayRecords(emojis: &emojis) ?? .list([])
        let body = node.messageSpans?.displayRecords(emojis: &emojis) ?? .list([])
        let glyphs = ((heading.asList ?? []) + (body.asList ?? [])).contains {
            guard case let .record(span) = $0 else { return false }
            return span["quote"] != nil || span["spoiler"] != nil || span["embedded"] != nil
        }
        if glyphs { emojis.removeAll() }
        let media = node.updatedMedia
        let thumb = glyphs ? nil : node.thumbnail(scale: System.backingScale)
        let key = thumb.map { "reply.\(slot).\($0.name)" }
        if thumbnail != key {
            if let thumbnail { images?.media.remove([thumbnail]) }
            thumbnail = key
            fetch.set(thumb?.fetch?())
            if let key, let thumb, let media {
                images?.media.update([key: .init(media: media, dimensions: thumb.dimensions) { [node] scale in
                    node.thumbnail(scale: scale)?.signal ?? .complete()
                }])
            }
        }
        let poll = node.pollIcon, size = node.pollIcon?.backingSize ?? .zero
        fields = [
            "slot": .int(slot), "glyphRevision": .int(revision), "glyphs": .bool(glyphs),
            "header": heading, "message": body, "headerLabel": .string(node.headerSpans?.spoken ?? ""), "messageLabel": .string(node.messageSpans?.spoken ?? ""),
            "hasMedia": .bool(media != nil), "thumbImage": .string(key.map(LoomMediaImages.name) ?? ""),
            "thumbRound": .bool((media as? TelegramMediaFile)?.isInstantVideo == true),
            "poll": .string(images?.named.name("poll.\(slot)", image: poll) ?? ""), "hasPoll": .bool(poll != nil),
            "pollW": .double(size.width), "pollH": .double(size.height)
        ]
    }

    func measure(_ width: CGFloat, images: ChatHeaderPanelContentImages) -> Value {
        if node.width != width || fields["height"] == nil {
            node.measureSize(width)
            let title = node.measuredHistoryHeader?.layout.size ?? .zero, body = node.measuredHistoryMessage?.layout.size ?? .zero
            fields = fields.merging(["height": .double(node.size.height), "mediaInset": .double(node.mediaInset),
                "headerWidth": .double(title.width), "headerHeight": .double(title.height),
                "messageWidth": .double(body.width), "messageHeight": .double(body.height)])
        }
        images.emojis.merge(emojis) { _, new in new }
        return .record(fields)
    }
}
