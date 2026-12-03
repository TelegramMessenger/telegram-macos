import AppKit
import InputDataUI
import LoomCore
import LoomUI
import TGUIKit

final class ContactsHeaderTitle: View {
    private static let document = try? LoomScreenSource.bundled(id: "contacts.header-title", bundle: .module).bundledDocument()

    private let registry = LoomHostText(limit: 1)
    private let loom: LoomView?

    required init(frame: NSRect) {
        let registry = self.registry
        loom = Self.document.map {
            LoomView(document: $0, frame: frame, trust: .app, rendersInitially: false, hostTextRegistry: registry)
        }
        super.init(frame: frame)
        layer?.masksToBounds = false
        if let loom {
            loom.backgroundToken = "clear"
            loom.acceptsFocus = false
            loom.layer?.masksToBounds = false
            if #available(macOS 14.0, *) {
                clipsToBounds = false
                loom.clipsToBounds = false
            }
            addSubview(loom)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func update(text: String, color: NSColor, maxWidth: CGFloat) {
        let attributed = NSAttributedString.initialize(string: text, color: color, font: .medium(.title))
        let layout = TextSystem.shapeAttributedText(attributed, maxWidth: max(1, maxWidth), alignment: .natural, lineLimit: 1)
        setFrameSize(layout?.size ?? .zero)
        guard let loom else { return }
        let spans: [Value]
        if let layout {
            let generation = registry.register("title", layout.withPaletteIdentity(loom.theme.identity))
            spans = [LoomHostText.span(id: "title", generation: generation, text: text)]
        } else {
            registry.unregister("title")
            spans = []
        }
        loom.performPresentationUpdate {
            loom.setFrameSize(bounds.size)
            loom.runtime.set("content", .list(spans))
            loom.updateNow()
        }
    }
}
