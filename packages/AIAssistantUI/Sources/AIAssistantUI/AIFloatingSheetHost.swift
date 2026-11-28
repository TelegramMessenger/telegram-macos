import Cocoa
import TGUIKit

final class AIFloatingSheetHost: View {
    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        layer?.masksToBounds = true
        backgroundColor = .clear
        autoresizingMask = [.width, .height]
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let view = super.hitTest(point)
        return view === self ? nil : view
    }

    func closeSheets(in window: Window) {
        for case let controller as ModalViewController in activeModalControllers(for: window) where controller.view.isDescendant(of: self) {
            controller.close(animationType: .common)
        }
    }

    static func parent(for window: Window, overlay: Window?, panel: AIFloatingPanelView?) -> NSView? {
        guard let overlay, window === overlay, let panel, panel.superview != nil else {
            return nil
        }
        return panel.sheets
    }
}
