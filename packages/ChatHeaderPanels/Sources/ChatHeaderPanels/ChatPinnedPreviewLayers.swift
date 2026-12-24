import Foundation
import ChatHistoryModel
import TelegramMedia
import NeuralActivityViews
import ChatInputText
import LoomCore
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramTheme
import TelegramCore
import PlatformServices; import FoundationUtils; import Colors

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
    func update(_ element: Element, size: CGSize, scale: CGFloat, space: LoomColorSpace, theme: LoomTheme) {
        surface.update(size: size, scale: scale, tint: theme.color(element.style.foreground, default: "text"), space: space)
    }
}

final class ReplyLayerBinding {
    let slot: Int
    private(set) var node: ReplyModel
    private let ready = MetaDisposable(), fetch = MetaDisposable()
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
        emojis.removeAll()
        let heading = node.headerSpans?.displayRecords(emojis: &emojis) ?? .list([])
        let body = node.messageSpans?.displayRecords(emojis: &emojis) ?? .list([])
        let media = node.updatedMedia
        let thumb = node.thumbnail(scale: System.backingScale)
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
            "slot": .int(slot), "header": heading, "message": body, "headerLabel": .string(node.headerSpans?.spoken ?? ""), "messageLabel": .string(node.messageSpans?.spoken ?? ""),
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
