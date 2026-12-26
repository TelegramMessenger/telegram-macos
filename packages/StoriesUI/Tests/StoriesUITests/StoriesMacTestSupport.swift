import Cocoa
import Colors
import LoomAppKit
import LoomSignalBridge
import UITestSupport
import XCTest

enum StoriesTestTheme {
    static let image: NSImage = {
        let image = NSImage(size: NSSize(width: 24, height: 24))
        image.lockFocus()
        PlatformColor.black.nsColor.setFill()
        NSRect(x: 2, y: 2, width: 20, height: 20).fill()
        image.unlockFocus()
        return image
    }()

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
