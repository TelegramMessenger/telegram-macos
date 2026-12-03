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
        var targetsByRect: [(rect: NSRect, make: (NSWindow, NSRect) -> AssistantDropTarget)] = []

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
            (sidebarRect, { window, winRect in
                AssistantDropTarget(
                    id: "plugin:assistant.unread",
                    zone: .sidebarPlugin,
                    chipLabel: "Plugin · Unread",
                    title: "Unread",
                    highlightRectInWindow: winRect,
                    view: content,
                    window: window,
                    metadata: ["pluginId": "assistant.unread"],
                    contextSummary: { "Manifest: plugin.json\nFiles: documents/main.loom, plugin.json" }
                )
            }),
            (editorRect, { window, winRect in
                AssistantDropTarget(
                    id: "editor:main.loom:L12",
                    zone: .editor,
                    chipLabel: "main.loom · L12",
                    title: "Unread · documents/main.loom",
                    highlightRectInWindow: winRect,
                    view: content,
                    window: window,
                    metadata: ["line": "L12", "selection": "Text(\"Unread\")"],
                    contextSummary: { "Document: documents/main.loom\nSelection: Text(\"Unread\")" }
                )
            }),
            (previewRect, { window, winRect in
                AssistantDropTarget(
                    id: "preview:PieChart",
                    zone: .previewElement,
                    chipLabel: "PieChart L16",
                    title: "Unread · PieChart",
                    highlightRectInWindow: winRect,
                    view: content,
                    window: window,
                    metadata: ["element": "PieChart", "lineStart": "16", "lineEnd": "16"],
                    contextSummary: { "Element: PieChart\nSource range: lines 16-16" }
                )
            }),
            (testsRect, { window, winRect in
                AssistantDropTarget(
                    id: "test:0:unread-count",
                    zone: .testResult,
                    chipLabel: "Failed · unread count",
                    title: "unread count",
                    symbol: "xmark.diamond",
                    highlightRectInWindow: winRect,
                    view: content,
                    window: window,
                    metadata: ["testName": "unread count", "passed": "false"],
                    contextSummary: { "Test: unread count (FAILED)\nFailure log:\nexpected 5 got 0" }
                )
            }),
        ]
        let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 1200, height: 760), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = content
        return (window, content)
    }

    private func makeOtherWindow(zone: AssistantContextZone, chip: String, summary: String) -> NSWindow {
        let view = MockContextView(frame: NSRect(x: 0, y: 0, width: 640, height: 500))
        view.targetsByRect = [
            (view.bounds, { window, winRect in
                AssistantDropTarget(
                    id: "\(zone.rawValue):\(chip)",
                    zone: zone,
                    chipLabel: chip,
                    title: chip,
                    highlightRectInWindow: winRect,
                    view: view,
                    window: window,
                    contextSummary: { summary }
                )
            })
        ]
        let window = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 640, height: 500), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        return window
    }

    func testDragAndDropOntoEachDeveloperZoneSetsMatchingContextAndChip() {
        let (window, _) = makeDeveloperWindow()
        defer { window.close() }
        let controller = AIFloatingContextDropController()
        var highlights: [AssistantContextZone?] = []
        controller.onHighlightChange = { target, _ in
            highlights.append(target?.zone)
        }

        XCTAssertEqual(AIFloatingContextDropController.dragUpdateInterval, 1.0 / 120.0, accuracy: 1e-6)

        controller.beginDrag()
        let hoveredEditor = controller.updateDrag(over: window, atWindowPoint: NSPoint(x: 420, y: 400))
        XCTAssertEqual(hoveredEditor?.zone, .editor)
        XCTAssertTrue(controller.isHighlighted)
        XCTAssertNotNil(controller.highlightRectInScreen)
        let attachedEditor = controller.endDrag()
        XCTAssertEqual(attachedEditor?.zone, .editor)
        XCTAssertEqual(controller.chipTitle, "Working with: main.loom · L12")
        XCTAssertTrue(controller.isDocked)
        XCTAssertTrue(controller.attachedTarget?.contextSummary()?.contains("Text(\"Unread\")") == true)

        controller.beginDrag()
        let hoveredPreview = controller.updateDrag(over: window, atWindowPoint: NSPoint(x: 900, y: 400))
        XCTAssertEqual(hoveredPreview?.zone, .previewElement)
        let attachedPreview = controller.endDrag()
        XCTAssertEqual(attachedPreview?.zone, .previewElement)
        XCTAssertEqual(controller.chipTitle, "Working with: PieChart L16")
        XCTAssertTrue(controller.attachedTarget?.contextSummary()?.contains("Source range: lines 16-16") == true)

        controller.beginDrag()
        let hoveredPlugin = controller.updateDrag(over: window, atWindowPoint: NSPoint(x: 120, y: 350))
        XCTAssertEqual(hoveredPlugin?.zone, .sidebarPlugin)
        let attachedPlugin = controller.endDrag()
        XCTAssertEqual(attachedPlugin?.zone, .sidebarPlugin)
        XCTAssertEqual(controller.chipTitle, "Working with: Plugin · Unread")
        XCTAssertTrue(controller.attachedTarget?.contextSummary()?.contains("plugin.json") == true)

        controller.beginDrag()
        let hoveredTest = controller.updateDrag(over: window, atWindowPoint: NSPoint(x: 500, y: 100))
        XCTAssertEqual(hoveredTest?.zone, .testResult)
        let attachedTest = controller.endDrag()
        XCTAssertEqual(attachedTest?.zone, .testResult)
        XCTAssertEqual(controller.chipTitle, "Working with: Failed · unread count")
        XCTAssertTrue(controller.attachedTarget?.contextSummary()?.contains("expected 5 got 0") == true)

        XCTAssertTrue(highlights.contains(.editor))
        XCTAssertTrue(highlights.contains(.previewElement))
        XCTAssertTrue(highlights.contains(.sidebarPlugin))
        XCTAssertTrue(highlights.contains(.testResult))
    }

    func testDragOntoSettingsAndChatWindowsWorksThroughContextProviderProtocol() {
        let settingsWindow = makeOtherWindow(zone: .settings, chip: "Appearance Settings", summary: "Screen: settings.appearance")
        let chatWindow = makeOtherWindow(zone: .chat, chip: "Design Team", summary: "Chat: Design Team (peer id 42)")
        defer {
            settingsWindow.close()
            chatWindow.close()
        }

        let controller = AIFloatingContextDropController()
        controller.beginDrag()
        _ = controller.updateDrag(over: settingsWindow, atWindowPoint: NSPoint(x: 300, y: 250))
        _ = controller.endDrag()
        XCTAssertEqual(controller.attachedTarget?.zone, .settings)
        XCTAssertEqual(controller.chipTitle, "Working with: Appearance Settings")
        XCTAssertTrue(controller.dockedWindow === settingsWindow)

        controller.beginDrag()
        _ = controller.updateDrag(over: chatWindow, atWindowPoint: NSPoint(x: 300, y: 250))
        _ = controller.endDrag()
        XCTAssertEqual(controller.attachedTarget?.zone, .chat)
        XCTAssertEqual(controller.chipTitle, "Working with: Design Team")
        XCTAssertTrue(controller.dockedWindow === chatWindow)
    }

    func testDropElsewhereLeavesFreeFloatingWithNoContextChangeAndDetachClearsContext() {
        let (window, _) = makeDeveloperWindow()
        defer { window.close() }
        let controller = AIFloatingContextDropController()
        var detachCalls = 0
        controller.onDetach = { detachCalls += 1 }

        controller.beginDrag()
        _ = controller.updateDrag(over: nil, atWindowPoint: .zero)
        XCTAssertFalse(controller.isHighlighted)
        XCTAssertNil(controller.endDrag())
        XCTAssertEqual(controller.state, .freeFloating)
        XCTAssertNil(controller.attachedTarget)
        XCTAssertNil(controller.chipTitle)

        controller.beginDrag()
        _ = controller.updateDrag(over: window, atWindowPoint: NSPoint(x: 420, y: 400))
        _ = controller.endDrag()
        XCTAssertEqual(controller.chipTitle, "Working with: main.loom · L12")
        XCTAssertTrue(controller.isDocked)

        controller.beginDrag()
        _ = controller.updateDrag(over: nil, atWindowPoint: .zero)
        XCTAssertFalse(controller.isHighlighted)
        XCTAssertNil(controller.endDrag())
        XCTAssertEqual(controller.state, .freeFloating)
        XCTAssertFalse(controller.isDocked)
        XCTAssertEqual(controller.chipTitle, "Working with: main.loom · L12")
        XCTAssertEqual(detachCalls, 0)

        controller.detach()
        XCTAssertNil(controller.attachedTarget)
        XCTAssertNil(controller.chipTitle)
        XCTAssertEqual(controller.state, .freeFloating)
        XCTAssertEqual(detachCalls, 1)
    }

    func testAttachmentChipFormattingAndDockedPositionClamping() {
        let attachment = AIAssistantAttachment(
            key: "loom-editor:main",
            title: "Unread · documents/main.loom",
            chipLabel: "main.loom · L12",
            symbol: "doc.text",
            zone: .editor,
            context: { "source" },
            commands: []
        )
        XCTAssertEqual(attachment.chipTitle, "Working with: main.loom · L12")
        XCTAssertEqual(attachment.symbol, "doc.text")
        XCTAssertEqual(attachment.zone, .editor)

        let center = AIFloatingContextDropController.dockedBubbleCenter(
            for: NSRect(x: 100, y: 100, width: 1200, height: 760),
            in: NSRect(x: 0, y: 0, width: 1440, height: 900),
            bubbleSize: NSSize(width: 56, height: 56)
        )
        XCTAssertLessThan(center.x, 1300)
        XCTAssertGreaterThan(center.x, 1200)
        XCTAssertGreaterThan(center.y, 100)
    }
}
