import Cocoa
import LoomAppKit
import LoomSignalBridge
import UITestSupport
import XCTest

enum StoriesTestTheme {
    static func installWithApplication() {
        _ = NSApplication.shared
        Hosts.prepare(); TestTheme.once
    }
}

extension XCTestCase {
    @discardableResult func show(_ view: NSView, style: NSWindow.StyleMask = .titled) -> NSWindow {
        let window = NSWindow(contentRect: view.bounds, styleMask: style, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        addTeardownBlock { window.contentView = nil; window.close() }
        return window
    }
}
