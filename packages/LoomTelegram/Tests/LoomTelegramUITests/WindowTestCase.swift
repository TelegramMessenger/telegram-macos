import AppKit
import XCTest
@testable import LoomCore
@testable import LoomUI

func mountTestView(_ view: LoomView, windows: inout [NSWindow], sRGB: Bool = false) -> LoomView {
    let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: true)
    window.isReleasedWhenClosed = false
    if sRGB { window.colorSpace = .sRGB }
    window.contentView = view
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
