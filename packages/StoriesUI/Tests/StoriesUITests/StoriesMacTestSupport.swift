import Cocoa
import LoomAppKit
import LoomCompiler
import LoomCore
import LoomTelegram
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
    func storyDocument(_ name: String) throws -> Document {
        let package = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try Document(data: try LoomScreenBuild.binary(at: package.appendingPathComponent("Sources/StoriesUI/Loom/\(name).loomb"), profile: .telegram))
    }

    @discardableResult func show(_ view: NSView, style: NSWindow.StyleMask = .titled) -> NSWindow {
        let window = NSWindow(contentRect: view.bounds, styleMask: style, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        addTeardownBlock { window.contentView = nil; window.close() }
        return window
    }
}
