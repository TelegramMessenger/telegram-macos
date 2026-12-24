import AppKit
@testable import LoomCore
@testable import LoomUI
import XCTest
@testable import LoomCore
@testable import LoomUI

typealias TestWindow = NSWindow
typealias TestHostView = NSView
typealias TestControl = LoomNativeControl
typealias TestMouse = NSEvent.EventType
typealias TestModifiers = NSEvent.ModifierFlags

func makeTestWindow(showing view: TestHostView) -> TestWindow {
    let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = view
    return window
}

func closeTestWindow(_ window: TestWindow, detach: Bool = false) {
    if detach { window.contentView = nil }
    window.close()
}

func makeNativeInputContext() -> LoomUIContext { RichInputRowTests.context { _ in } }

enum OffscreenWindow {
    case hidden, orderedFront
}

func mountTestView(_ view: LoomView, windows: inout [NSWindow], sRGB: Bool = false, offscreen: OffscreenWindow? = nil) -> LoomView {
    let frame = offscreen == nil ? view.frame : CGRect(origin: CGPoint(x: -12000, y: -12000), size: view.bounds.size)
    let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: offscreen == nil)
    window.isReleasedWhenClosed = false
    if sRGB { window.colorSpace = .sRGB }
    window.contentView = view
    if offscreen == .orderedFront { window.orderFrontRegardless() }
    windows.append(window)
    view.updateNow()
    return view
}

class WindowTestCase: XCTestCase {
    var windows: [NSWindow] = []

    func closeTestWindows(detach: Bool = false) {
        for window in windows {
            if detach { window.contentView = nil }
            window.close()
        }
        windows = []
    }

    override func tearDown() {
        closeTestWindows()
        super.tearDown()
    }
}

extension XCTestCase {
    func element(_ view: LoomView, _ match: (Element) -> Bool) -> Element? {
        var found: Element?
        view.runtime.root.forEachDescendant { if found == nil, match($0) { found = $0 } }
        return found
    }
}
