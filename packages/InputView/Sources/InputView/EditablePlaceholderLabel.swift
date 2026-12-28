import Foundation
import LoomCore
import LoomUI
#if canImport(PlatformTextMac)
import PlatformTextMac
#endif

final class EditablePlaceholderLabel {
    let view: LoomView
    private let hostText = LoomHostText(limit: 1, keepsTextForRegistration: true)
    private let inset: CGSize
    private var inkOutset: CGSize = .zero
    private var line = (top: CGFloat.zero, height: CGFloat.zero)
    private var source: (text: LoomCoreTextBackend.Label, width: CGFloat, lineLimit: Int)?

    var isVisible: Bool { view.value(of: "visible")?.isTruthy == true }
    var isAnimated: Bool { view.value(of: "motion")?.asString != "none" }

    var textFrame: CGRect { view.frame.insetBy(dx: inkOutset.width, dy: inkOutset.height) }

    init?() {
        guard let document = EditableLoom.document("input.editable.placeholder") else { return nil }
        let view = LoomView(document: document, trust: .app, rendersInitially: false, hostTextRegistry: hostText)
        guard case let .record(ink)? = view.value(of: "ink"),
              let x = ink["x"]?.asFiniteDouble, let y = ink["y"]?.asFiniteDouble else { return nil }
        inset = CGSize(width: x, height: y)
        self.view = view
        view.acceptsFocus = false
        view.backgroundToken = "clear"
        view.clipsEditor(false)
        view.updateNow()
    }

    func setContent(hasPlaceholder: Bool, textLength: Int, animated: Bool, rightToLeft: Bool, immediate: Bool) {
        view.dispatch("content", [.bool(hasPlaceholder), .int(textLength), .bool(animated), .bool(rightToLeft), .bool(immediate)])
    }

    func place(viewport: CGSize, documentHeight: CGFloat, lineLimit: Int32, rightToLeft: Bool, caret: Bool) -> CGRect? {
        let size = textFrame.size, line = caret ? self.line : (top: 0, height: size.height)
        view.dispatch("place", [.double(Double(viewport.width)), .double(Double(viewport.height)), .double(Double(documentHeight)),
                                      .double(Double(size.width)), .double(Double(line.height)), .int(Int(lineLimit)), .bool(rightToLeft), .bool(caret)])
        guard case let .record(position)? = view.value(of: "position"),
              let x = position["x"]?.asFiniteDouble, let y = position["y"]?.asFiniteDouble else { return nil }
        return CGRect(origin: CGPoint(x: x, y: CGFloat(y) - line.top), size: size).insetBy(dx: -inkOutset.width, dy: -inkOutset.height)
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
        let origin = textFrame.origin
        inkOutset = shape == nil ? .zero : inset
        if let shape, let metrics = shape.lines.first?.metrics, let first = shape.origins.first, let last = shape.origins.last {
            line = (first.y - metrics.ascent.rounded(), last.y - first.y + metrics.ascent.rounded() + metrics.descent.rounded())
        }
        view.performPresentationUpdate {
            view.frame = CGRect(origin: origin, size: shape?.size ?? .zero).insetBy(dx: -inkOutset.width, dy: -inkOutset.height)
            view.set("content", content)
            view.updateNow()
        }
    }

    func resize(_ width: CGFloat) {
        if let source { update(source.text, width: width, lineLimit: source.lineLimit) }
    }
}

extension LoomView {
    func clipsEditor(_ wanted: Bool) {
        clipsContent(wanted)
        if #available(macOS 14.0, *) { clipsToBounds = wanted }
    }
}
