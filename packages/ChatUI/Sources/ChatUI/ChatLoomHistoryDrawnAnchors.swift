import Cocoa
import HostedRows
import LoomAppKit; import FoundationUtils
import InputDataUI
import LoomUI
import Postbox
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramUtils

struct ChatLoomDrawnDustSnapshot {
    let windowFrame: CGRect
    let image: NSImage
    private let layers: [CALayer]

    init?(frame: CGRect, in root: NSView, layers: [CALayer]) {
        guard let window = root.window, let rootLayer = root.layer,
              let reference = layers.first(where: { LoomLayerSnapshot.opacity(of: $0, relativeTo: rootLayer) > 0 }) else { return nil }
        let model = reference.convert(reference.bounds, to: rootLayer)
        let displayed = LoomLayerSnapshot.frame(of: reference, relativeTo: rootLayer)
        let visible = root.bounds.intersection(root.visibleRect)
        let rect = frame.offsetBy(dx: displayed.minX - model.minX, dy: displayed.minY - model.minY).intersection(visible)
        guard let image = LoomLayerSnapshot.image(of: layers, in: rect, relativeTo: rootLayer, scale: window.backingScaleFactor) else { return nil }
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

extension ChatLoomHistoryList {
    private static let filePreviewKinds: [QuickPreviewMedia.Kind?] = {
        let source = LoomScreenSource.bundled(id: "chat.history.row-routing", bundle: .module)
        let document = try? source.bundledDocument()
        let kinds = document?.state.first { $0.name == "filePreviewKinds" }?.initial.asList ?? []
        return kinds.map { $0.asString.flatMap(QuickPreviewMedia.Kind.init(rawValue:)) }
    }()

    func drawnRootRect(_ rect: CGRect, target: ChatLoomDrawnRowTarget) -> CGRect {
        target.rootRect(rect)
    }

    private func drawnContentFrame(_ target: ChatLoomDrawnRowTarget) -> (frame: CGRect, bubbled: Bool) {
        let item = target.item
        let bubbled = item.isBubbled && item.hasBubble && target.bubble.width > 0 && target.bubble.height > 0
        return (drawnRootRect(target.bubble, target: target), bubbled)
    }

    func drawnGlow(for item: HostedRowItem) -> (host: LoomView, rect: NSRect, radius: CGFloat)? {
        guard let root = loomView, root.window != nil, let target = drawnTarget(for: item) else { return nil }
        let content = drawnContentFrame(target)
        let rect = content.bubbled ? content.frame : content.frame.insetBy(dx: -6, dy: -4)
        guard rect.width > 0, rect.height > 0, rect.intersects(root.bounds) else { return nil }
        return (root, rect, content.bubbled ? 16 : 10)
    }

    func drawnDustSnapshot(for item: HostedRowItem) -> ChatLoomDrawnDustSnapshot? {
        guard let root = loomView, let target = drawnTarget(for: item), let row = realizedRowElement(key: target.key) else { return nil }
        let renderLayers = LoomRowMotion.renderLayers(in: row)
        let layers = renderLayers + LoomRowMotion.nativeLayers(in: row, view: root, rowLayers: renderLayers)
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

    func drawnStickerPlayer(for item: HostedRowItem) -> (any ChatDrawnStickerPlayer)? {
        guard let owner = drawnOwner, let key = drawnKey(for: item), let player = owner.stickerPlayer(for: key),
              player.layer.superlayer != nil, loomView?.window != nil else { return nil }
        return player
    }

    func drawnMediaAnchor(for item: HostedRowItem) -> (view: NSView, rect: NSRect)? {
        guard let root = loomView, root.window != nil, let target = drawnTarget(for: item),
              let frame = target.regions.last(where: { $0.region == .media })?.frame else { return nil }
        let rect = drawnRootRect(frame, target: target)
        guard rect.width > 0, rect.height > 0, rect.intersects(root.visibleRect) else { return nil }
        return (root, rect)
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

    func drawnFile(atWindow point: NSPoint) -> QuickPreviewTarget? {
        guard let root = loomView, root.window != nil else { return nil }
        let rootPoint = root.convert(point, from: nil)
        guard let target = drawnTarget(atRoot: rootPoint), let preview = drawnPreview(target, atRoot: rootPoint) else { return nil }
        return (preview.media, QuickPreviewAnchor(view: root, rect: preview.frame))
    }

    func previewDrawnMedia(_ preview: ChatLoomDrawnPreview, target: ChatLoomDrawnRowTarget) -> Bool {
        guard let root = loomView, let window = root.window as? Window, window.isKeyWindow,
              let model = root.enclosingChatHistoryModel else { return false }
        return startModalPreviewHandle(model, window: window, context: target.item.context,
                                       initial: preview.media, anchor: QuickPreviewAnchor(view: root, rect: preview.frame))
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
        if let sticker = item as? ChatCompactStickerItem, !sticker.isLockdownPlaceholder, let file = sticker.media as? TelegramMediaFile, file.probablySticker,
           let frame = target.regions.first(where: { $0.region == .media && $0.frame.contains(local) })?.frame,
           let preview = Self.quickPreview(file, message: message) {
            return ChatLoomDrawnPreview(preview, drawnRootRect(frame, target: target))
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
            return .image(ImageMediaReference.message(message: reference, media: image))
        }
        guard let file = media as? TelegramMediaFile, filePreviewKinds.count == 64 else { return nil }
        let fileReference = FileMediaReference.message(message: reference, media: file)
        let flags = (file.isVideoSticker ? 1 : 0) | (file.isWebm ? 2 : 0) | (file.isAnimatedSticker ? 4 : 0)
            | (file.isChatStaticSticker ? 8 : 0) | (file.isVideo ? 16 : 0) | (file.isAnimated ? 32 : 0)
        guard let kind = filePreviewKinds[flags], kind != .image else { return nil }
        return .file(fileReference, kind)
    }
}
