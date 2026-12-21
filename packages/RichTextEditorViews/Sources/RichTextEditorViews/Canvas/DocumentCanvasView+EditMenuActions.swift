import PlatformServices
import AppKit

@available(macOS 12, *)
extension DocumentCanvasSession {
    func lookUpSelection() {
        let term = text(inGlobalRange: selFrom, selTo)
        guard !term.isEmpty else { return }
        let rect = caretRect(forGlobal: selFrom)
        view.showDefinition(for: NSAttributedString(string: term),
                       at: NSPoint(x: rect.minX, y: rect.maxY))
    }

    func shareSelection(from event: NSEvent) {
        let term = text(inGlobalRange: selFrom, selTo)
        guard !term.isEmpty else { return }
        guard let window = view.window else { return }
        Platform.current.sharing.showPicker(items: [.text(term)], relativeTo: CGRect(origin: event.locationInWindow, size: .zero),
                                            in: window, preferredEdge: .minY, completion: nil)
    }
}
