#if os(macOS)
import Foundation
import PlatformServices

struct EditorSelectionActions {
    var lookUp: (String, CGPoint, AnyObject) -> Void = { text, point, window in
        Platform.current.application.showDefinition(text, at: point, in: window)
    }
    var share: (String, CGPoint, AnyObject) -> Void = { text, point, window in
        Platform.current.sharing.showPicker(items: [.text(text)], relativeTo: CGRect(origin: point, size: .zero),
                                            in: window, preferredEdge: .minY, completion: nil)
    }
}

@available(macOS 12, *)
extension DocumentCanvasSession {
    func lookUpSelection() {
        let term = text(inGlobalRange: selFrom, selTo)
        guard !term.isEmpty, let window else { return }
        let rect = caretRect(forGlobal: selFrom)
        let point = windowPoint(fromCanvas: CGPoint(x: rect.minX, y: rect.maxY))
        selectionActions.lookUp(term, point, window)
    }

    func shareSelection(at pointInWindow: CGPoint) {
        let term = text(inGlobalRange: selFrom, selTo)
        guard !term.isEmpty, let window else { return }
        selectionActions.share(term, pointInWindow, window)
    }
}
#endif
