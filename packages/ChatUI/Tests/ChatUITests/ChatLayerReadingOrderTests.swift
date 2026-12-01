import XCTest
import AppKit
import TGUIKit
@testable import ChatUI

final class ChatLayerReadingOrderTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
        TGUIKitAccessibility.isEnabled = true
    }

    func testSenderNameAboveAReplyIsReadFirst() throws {
        let window = NSWindow(contentRect: NSMakeRect(0, 0, 400, 120), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let root = ChatLayerNode(id: "root")
        let scene = ChatLayerSceneView(frame: NSMakeRect(0, 0, 400, 120), ownedRoot: root)
        window.contentView = scene
        root.frame = scene.bounds

        let reply = ChatLayerNode(id: "reply")
        reply.accessibilityRole = .button
        reply.accessibilityLabel = "Reply"
        reply.frame = NSMakeRect(10, 30, 200, 38)
        let name = ChatLayerNode(id: "name")
        name.accessibilityRole = .staticText
        name.accessibilityLabel = "Sender"
        name.frame = NSMakeRect(10, 8, 60, 16)
        let text = ChatLayerNode(id: "text")
        text.accessibilityRole = .staticText
        text.accessibilityLabel = "Message"
        text.frame = NSMakeRect(10, 72, 120, 16)
        try root.setChildren([reply, name, text])
        scene.layoutSubtreeIfNeeded()

        let labels = (scene.accessibilityChildren() ?? []).compactMap { ($0 as? NSAccessibilityProtocol)?.accessibilityLabel() }
        XCTAssertEqual(labels, ["Sender", "Reply", "Message"])
    }
}

final class ChatLayerTextSpeechTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
        TGUIKitAccessibility.isEnabled = true
    }

    func testCustomEmojiPlaceholderIsNotSpoken() {
        let string = NSMutableAttributedString(string: "Cannot read 🤡")
        let placeholder = (string.string as NSString).range(of: "🤡")
        string.addAttribute(TextInputAttributes.embedded, value: NSNull(), range: placeholder)
        let layout = TextViewLayout(string)
        layout.measure(width: 300)
        let node = ChatLayerTextNode(id: "text", selectable: false)
        node.update(layout)
        XCTAssertEqual(node.accessibilityRole, .staticText)
        XCTAssertFalse(node.accessibilityValue?.contains("🤡") ?? true)
        XCTAssertTrue(node.accessibilityValue?.hasPrefix("Cannot read") ?? false)
    }
}
