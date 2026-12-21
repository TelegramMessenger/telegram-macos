import AppKit
import XCTest
@testable import LoomUI

final class SplitTestPane: LoomSplitPane {
    let view: NSView
    var insets = NSEdgeInsets()
    var slot: (CGFloat, CGFloat) = (0, 0)
    var events: [String] = []
    var overlay = false
    var dismissed = 0

    init(width: CGFloat = 100) {
        view = NSView(frame: NSRect(x: 0, y: 0, width: width, height: 300))
    }

    var splitPaneSlot: LoomSplitSlot { LoomSplitSlot(view) }
    var splitPaneInsets: NSEdgeInsets { insets }
    func splitPaneSetSlot(leading: CGFloat, trailing: CGFloat) { slot = (leading, trailing) }
    func splitPaneWillAppear(_ animated: Bool) { events.append("willAppear") }
    func splitPaneDidAppear(_ animated: Bool) { events.append("didAppear") }
    func splitPaneWillDisappear(_ animated: Bool) { events.append("willDisappear") }
    func splitPaneDidDisappear(_ animated: Bool) { events.append("didDisappear") }
    func splitPaneSetOverlayMode(_ overlay: Bool) { self.overlay = overlay }
    func splitPaneDismissOverlay() { dismissed += 1 }
}
