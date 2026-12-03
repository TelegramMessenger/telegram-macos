import AppKit
import InlineStickerLayer
import InputDataUI
import LoomCore
import LoomUI

final class PeerMediaTabCaptionLoomLibrary: GlassTabCaption {
    private static let document = try? LoomScreenSource.bundled(id: "peerinfo.media.tabcaption", bundle: .module).bundledDocument()
    private static let inkInset = CGSize(width: 2, height: 3)
    private let loom: LoomView
    private let texts: LoomHostText
    private var title: NSAttributedString?
    private var titleSize: CGSize = .zero
    private var needsTextUpdate = false

    var view: NSView { loom }

    init?() {
        guard let document = Self.document else { return nil }
        let texts = LoomHostText(limit: 1, keepsTextForRegistration: true)
        self.texts = texts
        loom = LoomView(document: document, frame: .zero, trust: .app, rendersInitially: false, hostTextRegistry: texts)
        loom.acceptsFocus = false
        loom.backgroundToken = "clear"
        if #available(macOS 14.0, *) {
            loom.clipsToBounds = false
        }
    }

    func updateTitle(_ title: NSAttributedString) -> CGSize {
        guard self.title != title else { return titleSize }
        self.title = title
        needsTextUpdate = true
        guard let layout = TextSystem.shapeAttributedText(title, maxWidth: .greatestFiniteMagnitude, alignment: .natural, lineLimit: 1) else {
            texts.unregister("caption")
            loom.runtime.set("spans", .list([]))
            titleSize = .zero
            return titleSize
        }
        let generation = texts.register("caption", layout.withPaletteIdentity(loom.theme.identity))
        loom.runtime.set("spans", LoomHostText.spans(id: "caption", generation: generation, text: title.string))
        titleSize = layout.size
        return titleSize
    }

    func placeTitle(in frame: CGRect) {
        let frame = titleSize == .zero ? .zero : frame.insetBy(dx: -Self.inkInset.width, dy: -Self.inkInset.height)
        guard loom.frame != frame || needsTextUpdate else { return }
        let render = needsTextUpdate
        needsTextUpdate = false
        loom.performPresentationUpdate {
            loom.frame = frame
            if render { loom.updateNow() }
        }
    }
}
