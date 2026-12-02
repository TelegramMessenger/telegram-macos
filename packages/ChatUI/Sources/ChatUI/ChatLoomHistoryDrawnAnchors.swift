import Cocoa
import ExternalVideoUtils
import HostedRows
import TGUIKit
import LoomUI
import Postbox
import TelegramContext
import TelegramCore
import TelegramMediaUtils
import TelegramUtils

struct ChatLoomDrawnDustSnapshot {
    let windowFrame: CGRect
    let image: NSImage
    private let layers: [CALayer]

    init?(frame: CGRect, in root: NSView, layers: [CALayer]) {
        guard let window = root.window, let rootLayer = root.layer,
              let reference = layers.first(where: { ChatLoomLayerSnapshot.opacity(of: $0, relativeTo: rootLayer) > 0 }) else { return nil }
        let model = reference.convert(reference.bounds, to: rootLayer)
        let displayed = ChatLoomLayerSnapshot.frame(of: reference, relativeTo: rootLayer)
        let visible = root.bounds.intersection(root.visibleRect)
        let rect = frame.offsetBy(dx: displayed.minX - model.minX, dy: displayed.minY - model.minY).intersection(visible)
        guard let image = ChatLoomLayerSnapshot.image(of: layers, in: rect, relativeTo: rootLayer, scale: window.backingScaleFactor) else { return nil }
        self.windowFrame = root.convert(rect, to: nil)
        self.image = NSImage(cgImage: image, size: rect.size)
        self.layers = layers
    }

    @discardableResult
    func start(_ apply: (CGRect, NSImage) -> Bool) -> Bool {
        guard apply(windowFrame, image) else { return false }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layers.forEach { $0.isHidden = true }
        CATransaction.commit()
        return true
    }
}

final class ChatLoomDrawnOverlayAnchor: NSView {
    static let glowLifetime: Double = 3
    var stamp = 0

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func isAccessibilityElement() -> Bool { false }
}

struct ChatLoomDrawnPreview: Equatable {
    let media: QuickPreviewMedia
    let frame: CGRect

    init(_ media: QuickPreviewMedia, _ frame: CGRect) {
        self.media = media
        self.frame = frame
    }
}

extension ChatLoomHistoryList {
    func drawnRootRect(_ rect: CGRect, target: ChatLoomDrawnRowTarget) -> CGRect {
        rect.offsetBy(dx: target.row.minX + target.dx, dy: target.row.minY)
    }

    private func drawnContentFrame(_ target: ChatLoomDrawnRowTarget) -> (frame: CGRect, bubbled: Bool) {
        let item = target.item
        let bubbled = item.isBubbled && item.hasBubble && target.bubble.width > 0 && target.bubble.height > 0
        return (drawnRootRect(target.bubble, target: target), bubbled)
    }

    func drawnGlow(for item: HostedRowItem) -> (host: CALayer, rect: NSRect, radius: CGFloat)? {
        guard let root = loomView, root.window != nil, let target = drawnTarget(for: item) else { return nil }
        let content = drawnContentFrame(target)
        let rect = content.bubbled ? content.frame : content.frame.insetBy(dx: -6, dy: -4)
        guard rect.width > 0, rect.height > 0, rect.intersects(root.bounds) else { return nil }
        let anchor = ChatLoomDrawnOverlayAnchor(frame: root.bounds)
        anchor.wantsLayer = true
        root.addSubview(anchor)
        guard let host = anchor.layer else {
            anchor.removeFromSuperview()
            return nil
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + ChatLoomDrawnOverlayAnchor.glowLifetime) { [weak anchor] in
            anchor?.removeFromSuperview()
        }
        return (host, rect, content.bubbled ? 16 : 10)
    }

    func drawnDustSnapshot(for item: HostedRowItem) -> ChatLoomDrawnDustSnapshot? {
        guard let root = loomView, let target = drawnTarget(for: item), let row = realizedRowElement(key: target.key) else { return nil }
        let renderLayers = ChatLoomHistoryRowMotion.renderLayers(in: row)
        let layers = renderLayers + ChatLoomHistoryRowMotion.nativeLayers(in: row, view: root, rowLayers: renderLayers)
        return ChatLoomDrawnDustSnapshot(frame: drawnContentFrame(target).frame, in: root, layers: layers)
    }

    func drawnReactionRect(for item: HostedRowItem, value: MessageReaction.Reaction) -> NSRect? {
        guard let root = loomView, root.window != nil, let key = drawnKey(for: item),
              let element = drawnPressable(key: key, id: ChatLoomDrawnReactions.iconID(value)), element.rendered else { return nil }
        let rect = root.rect(of: element)
        guard !rect.isEmpty, rect.intersects(root.visibleRect) else { return nil }
        return root.convert(rect, to: nil)
    }

    func playUnseenDrawnReaction(for item: HostedRowItem, checkUnseen: Bool, effects: EmojiScreenEffect) {
        guard let layout = ChatLoomDrawnReactions.layout(item), let first = layout.reactions.first,
              let effective = first.message.effectiveReactions(first.context.peerId, isTags: first.context.peerId == first.message.id.peerId),
              let peer = effective.recentPeers.first(where: { $0.isUnseen || !checkUnseen }),
              let reaction = layout.reactions.first(where: { $0.value.value == peer.value }),
              let root = loomView, let target = drawnTarget(for: item),
              let frame = target.regions.last(where: { $0.region == .reactions })?.frame,
              root.visibleRect.contains(drawnRootRect(frame, target: target)) else { return }
        reaction.runEffect(peer.value, peer.isLarge)
        if !peer.isLarge, let parent = root.window?.contentView {
            effects.playDrawnReactionCenter(reaction, in: parent)
        }
    }

    func drawnStickerContent(for item: HostedRowItem) -> ChatMediaContentView? {
        guard let owner = drawnOwner, let key = drawnKey(for: item),
              let view = owner.stickerContents.object(forKey: NSNumber(value: key)), view.window != nil, view.parent?.stableId == (item as? ChatHistoryMessageRow)?.message?.stableId else { return nil }
        return view
    }

    func drawnScreenEffectRect(for item: HostedRowItem) -> NSRect? {
        guard let root = loomView, root.window != nil, let target = drawnTarget(for: item) else { return nil }
        var frame = target.regions.last(where: { $0.region == .effect })?.frame ?? target.regions.last(where: { $0.region == .media })?.frame
        if frame == nil, let owner = drawnOwner {
            frame = (owner.visual.regions[target.key] ?? []).first(where: { $0.kind == .media })?.frame
        }
        let rect = frame.map { drawnRootRect($0, target: target) } ?? drawnContentFrame(target).frame
        guard rect.width > 0, rect.height > 0, rect.intersects(root.visibleRect) else { return nil }
        return root.convert(rect, to: nil)
    }

    func drawnFile(atWindow point: NSPoint) -> (QuickPreviewMedia, NSView?)? {
        guard let root = loomView, root.window != nil else { return nil }
        let rootPoint = root.convert(point, from: nil)
        guard let target = drawnTarget(atRoot: rootPoint), let preview = drawnPreview(target, atRoot: rootPoint) else { return nil }
        return (preview.media, previewAnchor(preview.frame, root: root))
    }

    private func previewAnchor(_ frame: CGRect, root: LoomView) -> NSView {
        let anchor: ChatLoomDrawnOverlayAnchor
        if let current = root.subviews.first(where: { ($0 as? ChatLoomDrawnOverlayAnchor)?.isHidden == true }) as? ChatLoomDrawnOverlayAnchor {
            anchor = current
        } else {
            anchor = ChatLoomDrawnOverlayAnchor(frame: frame)
            anchor.isHidden = true
            root.addSubview(anchor)
        }
        anchor.frame = frame
        anchor.stamp += 1
        let stamp = anchor.stamp
        DispatchQueue.main.asyncAfter(deadline: .now() + ChatLoomDrawnRowActions.proxyLifetime) { [weak anchor] in
            guard let anchor, anchor.stamp == stamp else { return }
            anchor.removeFromSuperview()
        }
        return anchor
    }

    func previewDrawnMedia(_ preview: ChatLoomDrawnPreview, target: ChatLoomDrawnRowTarget) -> Bool {
        guard let root = loomView, let window = root.window as? Window, window.isKeyWindow,
              let model = root.enclosingChatHistoryModel else { return false }
        return startModalPreviewHandle(model, window: window, context: target.item.context,
                                       initial: preview.media, anchor: previewAnchor(preview.frame, root: root))
    }

    func isDrawnPreviewContent(_ view: NSView, target: ChatLoomDrawnRowTarget, atRoot point: NSPoint) -> Bool {
        if let content = drawnStickerContent(for: target.item), view === content || view.isDescendant(of: content) {
            return true
        }
        return false
    }

    func drawnPreview(_ target: ChatLoomDrawnRowTarget, atRoot rootPoint: NSPoint) -> ChatLoomDrawnPreview? {
        guard let root = loomView, let owner = drawnOwner else { return nil }
        let local = target.local(rootPoint)
        let item = target.item
        guard let message = item.message, Self.allowsPreview(message) else { return nil }

        if let region = owner.visual.regions[target.key]?.last(where: { $0.kind == .media && $0.frame.contains(local) }),
           let (media, parent) = ChatLoomDrawnRowActions.visualPreview(region, item: item, owner: owner),
           let preview = Self.quickPreview(media, message: parent) {
            return ChatLoomDrawnPreview(preview, drawnRootRect(region.frame, target: target))
        }
        if let sticker = item as? ChatCompactStickerItem, let file = sticker.staticSticker,
           let frame = target.regions.first(where: { $0.region == .media && $0.frame.contains(local) })?.frame,
           let preview = Self.quickPreview(file, message: message) {
            return ChatLoomDrawnPreview(preview, drawnRootRect(frame, target: target))
        }
        if let content = drawnStickerContent(for: item), content.bounds.contains(content.convert(rootPoint, from: root)),
           let file = content.media as? TelegramMediaFile, file.probablySticker,
           let preview = Self.quickPreview(file, message: message) {
            let frame = root.convert(content.bounds, from: content)
            return ChatLoomDrawnPreview(preview, frame)
        }
        if let attachment = item as? ChatCompactAttachmentItem, attachment.contentFrame.contains(local),
           let preview = Self.graphicFilePreview(attachment.file, message: message, context: item.context) {
            return ChatLoomDrawnPreview(preview, drawnRootRect(attachment.contentFrame, target: target))
        }
        return nil
    }

    static func graphicFilePreview(_ file: TelegramMediaFile, message: Message, context: any AccountContextProtocol) -> QuickPreviewMedia? {
        guard file.isGraphicFile, lockdownFileRule(file) == .allow, let id = file.id, let size = file.dimensions,
              ChatLoomDrawnRichActions.status(file, parent: message, context: context) == .Local else { return nil }
        let original = TelegramMediaImageRepresentation(dimensions: size, resource: file.resource, progressiveSizes: [],
                                                        immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
        let image = TelegramMediaImage(imageId: id, representations: file.previewRepresentations + [original],
                                       immediateThumbnailData: file.immediateThumbnailData, reference: nil,
                                       partialReference: file.partialReference, flags: [])
        return quickPreview(image, message: message)
    }

    private static func allowsPreview(_ message: Message) -> Bool {
        !message.containsSecretMedia && !LockdownContentPolicy.restricts(message)
    }

    static func quickPreview(_ media: Media, message: Message) -> QuickPreviewMedia? {
        guard allowsPreview(message) else { return nil }
        let reference = MessageReference(message)
        if let image = media as? TelegramMediaImage {
            return .image(ImageMediaReference.message(message: reference, media: image), ImagePreviewModalView.self)
        }
        guard let file = media as? TelegramMediaFile else { return nil }
        let fileReference = FileMediaReference.message(message: reference, media: file)
        if file.isVideoSticker && !file.isWebm {
            return .file(fileReference, GifPreviewModalView.self)
        }
        if file.isAnimatedSticker || file.isWebm {
            return .file(fileReference, AnimatedStickerPreviewModalView.self)
        }
        if file.isChatStaticSticker {
            return .file(fileReference, StickerPreviewModalView.self)
        }
        if file.isVideo || file.isAnimated {
            return .file(fileReference, VideoPreviewModalView.self)
        }
        return nil
    }
}
