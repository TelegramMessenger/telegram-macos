import Cocoa
import LoomAppKit
import InputDataUI

final class AIFloatingSheetHost: NSView {
    override var isFlipped: Bool {
        return true
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        autoresizesSubviews = false
        layer?.disableActions()
        layer?.masksToBounds = true
        if #available(macOS 10.15, *) {
            layer?.cornerCurve = .continuous
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func accessibilityChildren() -> [Any]? {
        return super.accessibilityChildren().map { Platform.current.accessibility.readingOrder($0, header: nil) }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        return (event?.window as? Window)?.acceptFirstMouse ?? true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let view = super.hitTest(point)
        return view === self ? nil : view
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        for zone in AIFloatingPanelResize.cursorRects(in: bounds, flipped: isFlipped) {
            addCursorRect(zone.rect, cursor: AIFloatingPanelResize.cursor(for: zone.edges).nativeCursor)
        }
    }

    func closeSheets(in window: Window) {
        for case let controller as ModalPresentable in LoomModals.controllers(in: window) where controller.view.isDescendant(of: self) {
            controller.close(animationType: .common)
        }
    }

    static func parent(for window: NSWindow, overlay: Window?, panel: AIFloatingPanelView?) -> NSView? {
        guard let overlay, window === overlay, let panel, panel.isAttached else {
            return nil
        }
        return panel.sheets
    }
}
