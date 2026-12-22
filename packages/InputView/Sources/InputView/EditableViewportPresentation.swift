#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation
import LoomCore

final class EditableViewportPresentation {
    struct Layout {
        let document: CGRect
        let text: CGRect
        let animateText: Bool
        let animateEmoji: Bool
    }

    private static let document = EditableLoom.document("input.editable.viewport")
    private let runtime: LoomRuntime

    init?() {
        guard let document = Self.document else { return nil }
        runtime = LoomRuntime(document: document, trust: .app)
    }

    func layout(for viewport: CGSize, textHeight: CGFloat, anchor: CGFloat?, allowsAnimation: Bool,
                animatedTransition: Bool, textAttached: Bool, emojiAttached: Bool) -> Layout? {
        runtime.handle("configure", [.double(Double(viewport.height)), .double(Double(textHeight)), anchor.map { .double(Double($0)) } ?? .null,
                                     .bool(allowsAnimation), .bool(animatedTransition), .bool(textAttached), .bool(emojiAttached)])
        guard case let .record(layout)? = runtime.value(of: "layout"),
              let documentHeight = layout["documentHeight"]?.asFiniteDouble,
              let textY = layout["textY"]?.asFiniteDouble else { return nil }
        return Layout(document: CGRect(x: 0, y: 0, width: viewport.width, height: CGFloat(documentHeight)),
                      text: CGRect(x: 0, y: CGFloat(textY), width: viewport.width, height: textHeight),
                      animateText: layout["animateText"]?.isTruthy == true, animateEmoji: layout["animateEmoji"]?.isTruthy == true)
    }

    func allowsElasticity(documentHeight: CGFloat, viewportHeight: CGFloat) -> Bool {
        runtime.handle("elasticity", [.double(Double(documentHeight)), .double(Double(viewportHeight))])
        return runtime.value(of: "elastic")?.isTruthy == true
    }

    func cursorTarget(lineOrigin: CGPoint, documentHeight: CGFloat, viewportHeight: CGFloat, visible: CGRect) -> CGPoint? {
        let line: Value = .record(["x": .double(Double(lineOrigin.x)), "y": .double(Double(lineOrigin.y))])
        let bounds: Value = .record(["left": .double(Double(visible.minX)), "right": .double(Double(visible.maxX)),
                                     "top": .double(Double(visible.minY)), "bottom": .double(Double(visible.maxY))])
        runtime.handle("scrollToCursor", [line, .double(Double(documentHeight)), .double(Double(viewportHeight)), bounds])
        guard case let .record(target)? = runtime.value(of: "cursorTarget"),
              let x = target["x"]?.asFiniteDouble, let y = target["y"]?.asFiniteDouble else { return nil }
        return CGPoint(x: x, y: y)
    }
}
