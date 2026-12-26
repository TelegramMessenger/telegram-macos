import Foundation
import LoomCore
import LoomUI

final class EditableViewport {
    struct Layout {
        let documentHeight: CGFloat
        let text: CGRect
        let animateText: Bool
        let animateEmoji: Bool
    }

    private static let document = EditableLoom.document("input.editable.viewport") ?? Document(nodes: [Node(kind: .spacer)])
    let view: LoomView

    init(frame: CGRect, content: LoomView) {
        let mount = LoomHostedControl(content)
        view = LoomView(document: Self.document, frame: frame, media: { _, _ in mount }, trust: .app, rendersInitially: false)
        view.backgroundToken = "clear"
        view.acceptsFocus = false
        view.usesAppKitAccessibility = true
        view.clipsEditor(true)
    }

    func layout(for viewport: CGSize, textHeight: CGFloat, anchor: CGFloat?, allowsAnimation: Bool,
                animatedTransition: Bool, textAttached: Bool, emojiAttached: Bool) -> Layout? {
        view.runtime.handle("configure", [.double(Double(viewport.width)), .double(Double(viewport.height)), .double(Double(textHeight)), anchor.map { .double(Double($0)) } ?? .null,
                                          .bool(allowsAnimation), .bool(animatedTransition), .bool(textAttached), .bool(emojiAttached)])
        view.updateNow()
        guard case let .record(layout)? = view.runtime.value(of: "layout"),
              let documentHeight = layout["documentHeight"]?.asFiniteDouble,
              let textY = layout["textY"]?.asFiniteDouble else { return nil }
        return Layout(documentHeight: CGFloat(documentHeight), text: CGRect(x: 0, y: CGFloat(textY), width: viewport.width, height: textHeight),
                      animateText: layout["animateText"]?.isTruthy == true, animateEmoji: layout["animateEmoji"]?.isTruthy == true)
    }

    var offset: CGFloat { view.scrollElement(id: "editable-scroll")?.scrollOffset.y ?? 0 }

    func show(_ rect: CGRect, by handler: String) {
        view.runtime.handle(handler, [.double(Double(rect.minY)), .double(Double(rect.maxY))])
        if let target = view.runtime.value(of: "target")?.asFiniteDouble { view.scroll(id: "editable-scroll", toOffset: CGFloat(target), animated: false) }
        view.updateNow()
    }
}
