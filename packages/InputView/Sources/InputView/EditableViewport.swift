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
    private let page: LoomApplicationPage
    var view: any LoomPageView { page.platformView }

    init(frame: CGRect, content: LoomPlatformView) {
        let mount = LoomHostedControl(content)
        page = LoomApplicationPage(id: "input.editable.viewport", document: Self.document, context: .init(theme: .light, localize: { $0 }), initialState: [:], frame: frame, media: { _, _ in mount }, trust: .app)
        page.startSources()
        view.backgroundToken = "clear"
        view.acceptsFocus = false
        view.clipsEditor(true)
    }

    func layout(for viewport: CGSize, textHeight: CGFloat, anchor: CGFloat?, allowsAnimation: Bool,
                animatedTransition: Bool, textAttached: Bool, emojiAttached: Bool) -> Layout? {
        view.dispatch("configure", [.double(Double(viewport.width)), .double(Double(viewport.height)), .double(Double(textHeight)), anchor.map { .double(Double($0)) } ?? .null,
                                          .bool(allowsAnimation), .bool(animatedTransition), .bool(textAttached), .bool(emojiAttached)])
        view.updateNow()
        guard case let .record(layout)? = view.value(of: "layout"),
              let documentHeight = layout["documentHeight"]?.asFiniteDouble,
              let textY = layout["textY"]?.asFiniteDouble else { return nil }
        return Layout(documentHeight: CGFloat(documentHeight), text: CGRect(x: 0, y: CGFloat(textY), width: viewport.width, height: textHeight),
                      animateText: layout["animateText"]?.isTruthy == true, animateEmoji: layout["animateEmoji"]?.isTruthy == true)
    }

    var offset: CGFloat { view.scrollView("editable-scroll")?.scrollOffset.y ?? 0 }

    func show(_ rect: CGRect, by handler: String) {
        view.dispatch(handler, [.double(Double(rect.minY)), .double(Double(rect.maxY))])
        if let target = view.value(of: "target")?.asFiniteDouble { view.scrollRows(in: "editable-scroll", to: CGFloat(target), animated: false) }
        view.updateNow()
    }
}
