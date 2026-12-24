import ColorPalette
import Foundation
import LoomCore
import PlatformServices
import LoomUI

public protocol InputEmojiLayerAttachment: AnyObject {
    var attachmentLayer: SimpleLayer { get }
    var renderSize: CGSize { get }

    func hosted(in view: LoomView?)
    func setRenderFrame(_ frame: CGRect)
}

final class EditableEditorNativeMount: LoomHostFramedControl, LoomHostProvider {
    let nativeHost: LoomHost

    init(_ host: LoomHost) {
        nativeHost = host
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
}

private final class EditableEmojiMediaMount: LoomLayerProvider {
    let nativeContent: LoomHostLayer = SimpleLayer()
    let viewport = SimpleLayer()

    init() {
        viewport.anchorPoint = .zero
        viewport.masksToBounds = true
        layer.addSublayer(viewport)
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: LoomColorSpace, theme: LoomTheme) {}
}

final class EditableEmojiOverlay {
    var emojiLayerProvider: ((TextInputTextCustomEmojiAttribute, NSSize, InputViewTheme) -> (any InputEmojiLayerAttachment)?)?

    let documentView: LoomView
    private let viewport: SimpleLayer
    private let presentation: EditableInputEmojiPresentation
    private var attachments: [String: any InputEmojiLayerAttachment] = [:]
    private var attachmentOrder: [String] = []

    var emojiAttachments: [any InputEmojiLayerAttachment] { attachmentOrder.compactMap { attachments[$0] } }

    init(editorMount: LoomHostFramedControl) {
        let document = EditableInputEmojiPresentation.document ?? Document(nodes: [Node(kind: .spacer)])
        let mediaMount = EditableEmojiMediaMount()
        documentView = LoomView(document: document,
                                layers: { element in element.style.image == "editableEmojiMedia" ? mediaMount : nil },
                                trust: .app, rendersInitially: false)
        documentView.hostedLayerFilter = { $0.style.image == "editableEmojiMedia" }
        documentView.acceptsFocus = false
        documentView.passesThroughUnpainted = true
        documentView.backgroundToken = "clear"
        documentView.contentLayer.zPosition = 1
        documentView.layer?.masksToBounds = true
        if #available(macOS 14.0, *) {
            documentView.clipsToBounds = true
        }
        viewport = mediaMount.viewport
        presentation = EditableInputEmojiPresentation(runtime: documentView.runtime)
        documentView.media = { element, _ in
            element.style.image == "editableTextKit" ? editorMount : nil
        }
    }

    func containsMedia(at point: CGPoint) -> Bool {
        guard !attachments.isEmpty, viewport.frame.contains(point) else { return false }
        let local = CGPoint(x: point.x - viewport.frame.minX, y: point.y - viewport.frame.minY)
        return attachments.values.contains { $0.attachmentLayer.frame.contains(local) }
    }

    func place(at frame: CGRect, transition: ContainedViewLayoutTransition) {
        let oldFrame = viewport.frame
        if oldFrame != frame {
            documentView.runtime.set("textViewport", .list([.double(frame.minX), .double(frame.minY),
                                                          .double(frame.width), .double(frame.height)]))
            documentView.updateNow()
        }
        if oldFrame.size != frame.size {
            viewport.frame = CGRect(origin: oldFrame.origin, size: frame.size)
        }
        guard oldFrame.origin != frame.origin else { return }
        if !transition.isAnimated {
            viewport.removeAnimation(forKey: "position")
        }
        transition.updateFrame(layer: viewport, frame: frame)
    }

    func update(emojiRects: [(CGRect, TextInputTextCustomEmojiAttribute)], theme: InputViewTheme) {
        let hadMedia = !attachments.isEmpty
        let placements = emojiRects.isEmpty ? [] : presentation.placements(emojiRects)
        var active = Set<String>()
        for placement in placements {
            let attribute = emojiRects[placement.sourceIndex].1
            active.insert(placement.key)
            if let attachment = attachments[placement.key] {
                place(attachment, at: placement.frame)
            } else if let attachment = emojiLayerProvider?(attribute, placement.mediaSize, theme) {
                attachment.hosted(in: documentView)
                place(attachment, at: placement.frame, isNew: true)
                viewport.addSublayer(attachment.attachmentLayer)
                attachments[placement.key] = attachment
                attachmentOrder.append(placement.key)
            }
        }

        for key in attachmentOrder.filter({ !active.contains($0) }) {
            let attachment = attachments.removeValue(forKey: key)
            attachment?.hosted(in: nil)
            attachment?.attachmentLayer.removeFromSuperlayer()
        }
        attachmentOrder.removeAll { !active.contains($0) }
        let hasMedia = !attachments.isEmpty
        if hadMedia != hasMedia {
            documentView.runtime.set("hasMedia", .bool(hasMedia))
            documentView.updateNow()
        }
    }

    private func place(_ attachment: any InputEmojiLayerAttachment, at frame: CGRect, isNew: Bool = false) {
        let layer = attachment.attachmentLayer
        if isNew || layer.frame.size != frame.size {
            attachment.setRenderFrame(presentation.mediaFrame(in: frame.size, for: attachment.renderSize))
        }
        if layer.frame != frame { layer.frame = frame }
    }
}
