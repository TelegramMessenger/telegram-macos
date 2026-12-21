import CoreGraphics
import LoomCore
import LoomUI

final class EditablePlaceholderLabel {
    let view: LoomView
    private let hostText = LoomHostText(limit: 1, keepsTextForRegistration: true)
    private let inset: CGSize
    private(set) var inkOutset: CGSize = .zero
    private var source: (text: LoomCoreTextBackend.Label, width: CGFloat, lineLimit: Int)?

    var textFrame: CGRect {
        view.frame.insetBy(dx: inkOutset.width, dy: inkOutset.height)
    }

    func frame(at origin: CGPoint) -> CGRect {
        CGRect(origin: origin, size: textFrame.size).insetBy(dx: -inkOutset.width, dy: -inkOutset.height)
    }

    init?() {
        guard let document = EditablePlaceholderPresentation.document else { return nil }
        let view = LoomView(document: document, trust: .app, rendersInitially: false, hostTextRegistry: hostText)
        guard case let .record(ink)? = view.runtime.value(of: "ink"),
              let x = ink["x"]?.asFiniteDouble, let y = ink["y"]?.asFiniteDouble else { return nil }
        inset = CGSize(width: x, height: y)
        self.view = view
        view.acceptsFocus = false
        view.backgroundToken = "clear"
        view.layer?.masksToBounds = false
        if #available(macOS 14.0, *) {
            view.clipsToBounds = false
        }
    }

    func update(_ text: LoomCoreTextBackend.Label, width: CGFloat, lineLimit: Int) {
        if let source, source.text == text, source.width == width, source.lineLimit == lineLimit { return }
        source = (text, width, lineLimit)

        let linked = text.extractingLinks()
        let shape = linked.label.layout(width: max(width, CGFloat.leastNonzeroMagnitude), lineLimit: lineLimit, alignment: .natural)
        let content: Value
        if let shape {
            let generation = hostText.register("text", shape.withLinks(linked.links, paletteIdentity: view.theme.identity))
            content = LoomHostText.spans(id: "text", generation: generation, text: text.string)
        } else {
            hostText.unregister("text")
            content = .list([])
        }
        let origin = view.frame.insetBy(dx: inkOutset.width, dy: inkOutset.height).origin
        inkOutset = shape == nil ? .zero : inset
        view.performPresentationUpdate {
            view.frame = CGRect(origin: origin, size: shape?.size ?? .zero).insetBy(dx: -inkOutset.width, dy: -inkOutset.height)
            view.runtime.set("content", content)
            view.updateNow()
        }
    }

    func resize(_ width: CGFloat) {
        guard let source else { return }
        update(source.text, width: width, lineLimit: source.lineLimit)
    }
}
