import Colors; import Foundation; import LoomCore; import LoomUI; import PlatformServices
import RichTextEditorCore

@available(macOS 12, *)
final class HostedEmojiLayer {
    private let attachment: EditorEmojiLayer
    private let renderSize: CGSize
    private(set) var canvasFrame: CGRect
    private var playable = false

    init(_ attachment: EditorEmojiLayer, canvasFrame: CGRect, overlay: LoomPresentationHost) {
        self.attachment = attachment
        self.canvasFrame = canvasFrame
        renderSize = canvasFrame.size
        attachment.setPlayable(false)
        attachment.layer.frame = canvasFrame
        if let layer = attachment.layer.appKitLayer { overlay.layer?.addSublayer(layer) }
        attachment.hosted(overlay)
    }

    deinit {
        if playable { attachment.setPlayable(false) }
        attachment.hosted(nil)
        attachment.layer.removeFromSuperlayer()
    }

    func place(at frame: CGRect) {
        canvasFrame = frame
        let renderFrame = CGRect(origin: frame.origin, size: renderSize)
        if attachment.layer.frame != renderFrame { attachment.layer.frame = renderFrame }
    }

    func update(visible: CGRect, prefetched: CGRect) {
        let hidden = !prefetched.intersects(canvasFrame)
        if attachment.layer.isHidden != hidden { attachment.layer.isHidden = hidden }
        let next = !hidden && visible.intersects(canvasFrame)
        if playable != next {
            playable = next
            attachment.setPlayable(next)
        }
    }
}

@available(macOS 12, *)
extension DocumentCanvasSession {
    static func regionIsCode(_ ref: TextNodeRef) -> Bool {
        switch ref {
        case .code, .codeLanguage: return true
        default: return false
        }
    }

    func caretIsInCodeRegion() -> Bool {
        guard let (region, _) = leafRegion(containingGlobal: head) else { return false }
        return Self.regionIsCode(region.ref)
    }

    func insertEmoji(id: String, altText: String?) {
        guard !boxes.isEmpty else { return }
        if selectionIsEntirelyInCodeLanguageRegion() || caretIsInCodeRegion() { return }
        let ref = EmojiRef(id: id, instanceID: BlockID.generate().rawValue, altText: altText)
        editing {
            if selFrom != selTo { applySelectionReplace(globalFrom: selFrom, globalTo: selTo, text: "") }
            guard let (region, local) = prepareInlineInsertion() else { return }
            if Self.regionIsCode(region.ref) { return }
            var attrs = typingAttributeDict(region: region, atLocal: local)
            let font = LoomFont.attribute(attrs[.font]) ?? LoomFont.systemFont(ofSize: LoomFont.systemFontSize)
            attrs[.attachment] = EmojiTextAttachment(ref: ref, scale: mapper.emojiScale,
                                                     renderBoost: mapper.emojiRenderBoost(forFont: font)).attribute
            replaceInlineAtom(in: region, from: local, to: local, attributes: attrs)
        }
    }

    func syncEmojiViews() {
        if emojiLayers.isEmpty && !root.containsTextLayout(where: { $0.hasAttachments }) {
            return
        }
        var present = Set<String>()
        present.reserveCapacity(emojiLayers.count)
        let managesLayers = emojiLayerProvider != nil || !emojiLayers.isEmpty
        if managesLayers {
            Platform.current.compositor.begin(animated: false)
        }
        defer { if managesLayers { Platform.current.compositor.commit() } }

        func process(layout: BlockLayout, canvasOrigin: CGPoint) {
            guard layout.hasAttachments else { return }
            for item in layout.emojiAttachments() {
                let canvasRect = item.rect.offsetBy(dx: canvasOrigin.x, dy: canvasOrigin.y)
                    .insetBy(dx: -item.renderBoost / 2, dy: -item.renderBoost / 2)
                present.insert(item.instanceID)
                if let layer = emojiLayers[item.instanceID] {
                    layer.place(at: canvasRect)
                } else if let attachment = emojiLayerProvider?(item.id, canvasRect.size) {
                    emojiLayers[item.instanceID] = HostedEmojiLayer(attachment, canvasFrame: canvasRect, overlay: emojiOverlay)
                }
            }
        }

        root.forEachVisibleTextLayout { layout, _, _, origin in
            process(layout: layout, canvasOrigin: origin)
        }
        for (iid, _) in emojiLayers where !present.contains(iid) { emojiLayers[iid] = nil }
        cullEmojiLayers()
    }

    func cullEmojiLayers() {
        guard !emojiLayers.isEmpty else { return }
        let prefetched = (view.enclosingScrollView?.documentVisibleRect ?? bounds).insetBy(dx: -emojiCullMargin, dy: -emojiCullMargin)
        let playableWindow = view.window.map { $0.isKeyWindow || !$0.canBecomeKey } == true
        let visible = playableWindow && !emojiOverlay.isHiddenOrHasHiddenAncestor ? emojiOverlay.visibleRect : .zero
        Platform.current.compositor.batch(animated: false) { for host in emojiLayers.values { host.update(visible: visible, prefetched: prefetched) } }
    }
}
