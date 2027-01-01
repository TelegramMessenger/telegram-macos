import AppKit
import XCTest
@testable import LoomUI

final class SplitTestPane: LoomSplitPane {
    let view: NSView
    var events: [String] = []

    init(width: CGFloat = 100) {
        view = NSView(frame: NSRect(x: 0, y: 0, width: width, height: 300))
    }

    var splitPaneView: LoomPlatformView { view }
    func splitPaneWillAppear(_ animated: Bool) { events.append("willAppear") }
    func splitPaneDidAppear(_ animated: Bool) { events.append("didAppear") }
    func splitPaneWillDisappear(_ animated: Bool) { events.append("willDisappear") }
    func splitPaneDidDisappear(_ animated: Bool) { events.append("didDisappear") }
}
