import Cocoa
import LoomCompiler
import LoomCore
import XCTest
@testable import EntertainmentUI

extension EntertainmentHostedPageViewTests {
    func testHostedAccessibilityChildrenRemainExposed() throws {
        let hosted = NSView(frame: .zero)
        let child = directPage("entertainment.stickers", [Node(kind: .text, props: [
            Prop(.text, .constant(.string("Emoji on the page"))),
            Prop(.accessibilityRole, .constant(.string("button"))),
        ])], frame: NSRect(x: 0, y: 0, width: 350, height: 510))
        hosted.addSubview(child.platformView)
        let host = pageHost(EntertainmentHostedPageControl(hosting: hosted)), root = host.platformView!
        let window = NSWindow(contentRect: root.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = root
        defer { window.close() }

        let children = try XCTUnwrap(root.accessibilityChildren())
        let exposed = NSAccessibility.unignoredChildren(from: children)
        XCTAssertTrue(exposed.contains { view in
            (view as? NSAccessibilityElement)?.accessibilityLabel() == "Emoji on the page"
        })
    }
}
