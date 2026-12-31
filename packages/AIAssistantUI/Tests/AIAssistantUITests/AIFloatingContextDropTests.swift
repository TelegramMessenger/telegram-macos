import AppKit
import LoomUI
import XCTest
@testable import AIAssistantUI

final class AIFloatingContextDropTests: XCTestCase {
    override class func setUp() {
        super.setUp()
        _ = NSApplication.shared
    }

    private final class MockContextView: NSView, AssistantContextProviding {
        typealias Target = (rect: NSRect, make: (NSWindow, NSRect) -> AssistantDropTarget)
        var targetsByRect: [Target] = []

        func target(
            in rect: NSRect, id: String, zone: AssistantContextZone, chip: String,
            title: String? = nil, symbol: String? = nil, metadata: [String: String] = [:], summary: String
        ) -> Target {
            (rect, { window, windowRect in
                AssistantDropTarget(id: id, zone: zone, chipLabel: chip, title: title ?? chip, symbol: symbol,
                                    highlightRectInWindow: windowRect, view: self, window: window, metadata: metadata, contextSummary: { summary })
            })
        }

        func assistantContextTarget(atWindowPoint point: NSPoint) -> AssistantDropTarget? {
            guard let window else { return nil }
            let local = convert(point, from: nil)
            for entry in targetsByRect where entry.rect.contains(local) {
                let winRect = convert(entry.rect, to: nil)
                return entry.make(window, winRect)
            }
            return nil
        }
    }

    private func makeDeveloperWindow() -> (NSWindow, MockContextView) {
        let content = MockContextView(frame: NSRect(x: 0, y: 0, width: 1200, height: 760))
        let sidebarRect = NSRect(x: 0, y: 0, width: 240, height: 700)
        let editorRect = NSRect(x: 240, y: 220, width: 480, height: 480)
        let previewRect = NSRect(x: 720, y: 220, width: 480, height: 480)
        let testsRect = NSRect(x: 240, y: 0, width: 960, height: 220)

        content.targetsByRect = [
            content.target(in: sidebarRect, id: "plugin:assistant.unread", zone: .sidebarPlugin,
                           chip: "Plugin · Unread", title: "Unread", metadata: ["pluginId": "assistant.unread"],
                           summary: "Manifest: plugin.json\nFiles: documents/main.loom, plugin.json"),
            content.target(in: editorRect, id: "editor:main.loom:L12", zone: .editor,
                           chip: "main.loom · L12", title: "Unread · documents/main.loom",
                           metadata: ["line": "L12", "selection": "Text(\"Unread\")"],
                           summary: "Document: documents/main.loom\nSelection: Text(\"Unread\")"),
            content.target(in: previewRect, id: "preview:PieChart", zone: .previewElement,
                           chip: "PieChart L16", title: "Unread · PieChart",
                           metadata: ["element": "PieChart", "lineStart": "16", "lineEnd": "16"],
                           summary: "Element: PieChart\nSource range: lines 16-16"),
            content.target(in: testsRect, id: "test:0:unread-count", zone: .testResult,
                           chip: "Failed · unread count", title: "unread count", symbol: "xmark.diamond",
                           metadata: ["testName": "unread count", "passed": "false"],
                           summary: "Test: unread count (FAILED)\nFailure log:\nexpected 5 got 0"),
        ]
        let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 1200, height: 760), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = content
        return (window, content)
    }

    private func makeOtherWindow(zone: AssistantContextZone, chip: String, summary: String) -> NSWindow {
        let view = MockContextView(frame: NSRect(x: 0, y: 0, width: 640, height: 500))
        view.targetsByRect = [view.target(in: view.bounds, id: "\(zone.rawValue):\(chip)", zone: zone, chip: chip, summary: summary)]
        let window = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 640, height: 500), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        return window
    }

    func testResolverFindsEachDeveloperZoneWithItsContextAndChip() throws {
        let (window, _) = makeDeveloperWindow()
        defer { window.close() }
        let cases: [(NSPoint, AssistantContextZone, String, String)] = [
            (NSPoint(x: 420, y: 400), .editor, "main.loom · L12", "Text(\"Unread\")"),
            (NSPoint(x: 900, y: 400), .previewElement, "PieChart L16", "Source range: lines 16-16"),
            (NSPoint(x: 120, y: 350), .sidebarPlugin, "Plugin · Unread", "plugin.json"),
            (NSPoint(x: 500, y: 100), .testResult, "Failed · unread count", "expected 5 got 0"),
        ]
        for (point, zone, chip, summary) in cases {
            let target = try XCTUnwrap(AssistantContextResolver.resolve(in: window, atWindowPoint: point))
            XCTAssertEqual(target.zone, zone)
            XCTAssertEqual(target.chipTitle, "Working with: \(chip)")
            XCTAssertNotNil(target.highlightRectInScreen)
            XCTAssertTrue(target.contextSummary()?.contains(summary) == true)
        }
    }

    func testEachAccountKeepsItsOwnConversationForTheSamePlace() {
        let first = AIAssistantEmbeddedChat.conversationStoreKey("loom-screen:privacy", account: 1)
        let second = AIAssistantEmbeddedChat.conversationStoreKey("loom-screen:privacy", account: 2)
        XCTAssertNotEqual(first, second)
    }

    func testAttachmentChipFormattingAndDockedPositionClamping() {
        let attachment = AIAssistantAttachment(
            key: "loom-editor:main",
            title: "Unread · documents/main.loom",
            chipLabel: "main.loom · L12",
            symbol: AssistantContextZone.editor.defaultSymbol,
            context: { "source" },
            commands: []
        )
        XCTAssertEqual(attachment.chipTitle, "Working with: main.loom · L12")
        XCTAssertEqual(attachment.symbol, "doc.text")
        XCTAssertEqual(AIAssistantAttachment(key: "", title: "", context: { nil }, commands: []).symbol, AssistantContextZone.window.defaultSymbol)

        let center = AIFloatingContextDropController.dockedBubbleCenter(
            for: NSRect(x: 100, y: 100, width: 1200, height: 760),
            in: NSRect(x: 0, y: 0, width: 1440, height: 900),
            bubbleSize: NSSize(width: 56, height: 56)
        )
        XCTAssertLessThan(center.x, 1300)
        XCTAssertGreaterThan(center.x, 1200)
        XCTAssertGreaterThan(center.y, 100)
    }

    func testDirectAttachmentRebindsWindowNotificationsAndUndockKeepsTheAttachment() throws {
        let first = makeOtherWindow(zone: .settings, chip: "Appearance Settings", summary: "Screen: settings.appearance")
        let second = makeOtherWindow(zone: .chat, chip: "Design Team", summary: "Chat: Design Team (peer id 42)")
        defer {
            first.close()
            second.close()
        }
        let point = NSPoint(x: 300, y: 250)
        let firstTarget = try XCTUnwrap(AssistantContextResolver.resolve(in: first, atWindowPoint: point))
        let secondTarget = try XCTUnwrap(AssistantContextResolver.resolve(in: second, atWindowPoint: point))
        XCTAssertEqual(firstTarget.zone, .settings)
        XCTAssertEqual(firstTarget.chipTitle, "Working with: Appearance Settings")
        XCTAssertEqual(secondTarget.zone, .chat)
        XCTAssertEqual(secondTarget.chipTitle, "Working with: Design Team")
        let controller = AIFloatingContextDropController()
        var moved: [NSWindow] = []
        var detached = 0
        controller.onDockedWindowMoved = { moved += [$0].compactMap { $0 as? NSWindow } }
        controller.onDetach = { detached += 1 }
        let notifications = NotificationCenter.default

        controller.attach(to: try XCTUnwrap(firstTarget.window))
        notifications.post(name: NSWindow.didMoveNotification, object: first)
        controller.attach(to: try XCTUnwrap(secondTarget.window))
        notifications.post(name: NSWindow.willCloseNotification, object: first)
        notifications.post(name: NSWindow.didResizeNotification, object: first)
        notifications.post(name: NSWindow.didResizeNotification, object: second)
        XCTAssertEqual(moved, [first, second])
        XCTAssertEqual(detached, 0)

        controller.undockKeepingContext()
        notifications.post(name: NSWindow.didMoveNotification, object: second)
        notifications.post(name: NSWindow.willCloseNotification, object: second)
        XCTAssertEqual(moved, [first, second])
        XCTAssertEqual(detached, 0)
        controller.detach()
        controller.detach()
        XCTAssertEqual(detached, 1)

        controller.attach(to: try XCTUnwrap(secondTarget.window))
        notifications.post(name: NSWindow.willCloseNotification, object: second)
        notifications.post(name: NSWindow.didResizeNotification, object: second)
        XCTAssertEqual(detached, 2)
        XCTAssertEqual(moved, [first, second])
    }
}
