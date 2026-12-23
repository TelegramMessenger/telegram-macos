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

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        super.tearDown()
    }
}
