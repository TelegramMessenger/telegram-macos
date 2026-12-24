import AppKit
import AssistantStudioEditor
import LoomCompiler
import LoomCore
import LoomPlugins
import LoomTools
@_spi(LoomTools) import LoomUI
import XCTest
@testable import AssistantStudio

final class DeveloperBubbleDropTests: StudioTestCase {
    override class func setUp() {
        super.setUp()
        _ = NSApplication.shared
        LoomCompilation.useInProcessCompiler()
    }

    func testDragAndDropAcrossEveryDeveloperWindowZoneSetsExactContextChipAndRunsScriptedTurn() throws {
        ok(agent.perform("addon_new", ["kind": "panel", "name": "Unread", "id": "assistant.unread"]))
        let model = StudioScriptedModel(turns: [], tick: 0.001)
        var activeWorkbench: StudioWorkbench?
        let items = StudioWorkbench.browserItems(studio: studio) { id in
            let wb = StudioWorkbench(studio: self.studio, model: model, projectID: id)
            wb.session.streamer.charactersPerTick = 32
            wb.session.streamer.tick = 0.001
            wb.session.streamer.removalPause = 0.001
            wb.session.syncDelay = 0.01
            activeWorkbench = wb
            return wb
        }
        let suite = "BubbleDropTest.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        let pluginIdx = try XCTUnwrap(items.firstIndex { $0.pluginID == "assistant.unread" })
        XCTAssertEqual(StudioWorkbench.selectedItem(in: items, projectID: "assistant.unread"), pluginIdx)
        XCTAssertEqual(StudioWorkbench.selectedItem(in: items, projectID: "assistant.missing"), 0)
        XCTAssertEqual(StudioWorkbench.selectedItem(in: items, projectID: nil), 0)
        let browser = LoomEditorBrowserView(items: items, selected: pluginIdx, frame: NSRect(x: 0, y: 0, width: 1380, height: 840), layoutStore: LoomEditorLayoutStore(defaults: defaults, prefix: "drop."))
        let window = NSWindow(contentRect: browser.frame, styleMask: [.titled, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        LoomEditorWindowStyle.configure(window)
        window.isReleasedWhenClosed = false
        window.contentView = browser
        window.contentView?.layoutSubtreeIfNeeded()
        defer { activeWorkbench?.session.stop(); browser.releaseAllEditors(); window.close() }

        XCTAssertTrue(waitUntil(5) { browser.editor?.preview != nil && activeWorkbench != nil })
        let editor = try XCTUnwrap(browser.editor)
        let workbench = try XCTUnwrap(activeWorkbench)
        editor.layoutSubtreeIfNeeded()
        editor.preview?.updateNow()

        func drop(at point: NSPoint) throws -> AssistantDropTarget {
            let target = try XCTUnwrap(AssistantContextResolver.resolve(in: window, atWindowPoint: point))
            workbench.session.attachContext(target)
            workbench.bubble.open(in: editor, target: target)
            return target
        }

        let pluginRect = try XCTUnwrap(browser.sidebarRowRectInWindow(forItemIndex: pluginIdx))
        let pluginTarget = try drop(at: NSPoint(x: pluginRect.midX, y: pluginRect.midY))
        XCTAssertEqual(pluginTarget.zone, .sidebarPlugin)
        XCTAssertEqual(workbench.session.attachedContext?.chipTitle, "Working with: Plugin · Unread")
        XCTAssertTrue(pluginTarget.contextSummary()?.contains("plugin.json") == true)

        XCTAssertEqual(workbench.bubble.view.frame, StudioBubbleLayout.frame(in: editor.bounds.size))
        window.setContentSize(NSSize(width: 1200, height: 560))
        browser.layoutSubtreeIfNeeded()
        XCTAssertEqual(workbench.bubble.view.frame, StudioBubbleLayout.frame(in: editor.bounds.size))
        XCTAssertLessThan(workbench.bubble.view.frame.height, StudioBubbleLayout.size.height)
        window.setContentSize(NSSize(width: 1380, height: 840))
        browser.layoutSubtreeIfNeeded()
        XCTAssertEqual(workbench.bubble.view.frame, StudioBubbleLayout.frame(in: editor.bounds.size))

        editor.select((editor.source as NSString).range(of: #"Header(text: "Unread")"#))
        let editorTarget = try drop(at: try XCTUnwrap(editor.zoneCenterInWindow(for: .editor)))
        XCTAssertEqual(editorTarget.zone, .editor)
        XCTAssertTrue(editorTarget.contextSummary()?.contains(#"Header(text: "Unread")"#) == true)

        let previewTarget = try drop(at: try XCTUnwrap(editor.zoneCenterInWindow(for: .previewElement, index: 0)))
        XCTAssertEqual(previewTarget.zone, .previewElement)
        XCTAssertNotNil(previewTarget.metadata["lineStart"])

        editor.setSource(editor.source.replacingOccurrences(of: #"Header(text: "Unread")"#, with: #"Header(text: "BrokenTitle")"#))
        workbench.session.flushUserEdits()
        editor.runTests()
        XCTAssertTrue(waitUntil(10) { !workbench.session.isBusy && !editor.testResults.isEmpty })
        editor.layoutSubtreeIfNeeded()
        let failIndex = try XCTUnwrap(editor.testResults.firstIndex { !$0.passed })
        let testTarget = try drop(at: try XCTUnwrap(editor.zoneCenterInWindow(for: .testResult, index: failIndex)))
        XCTAssertEqual(testTarget.zone, .testResult)
        XCTAssertTrue(testTarget.contextSummary()?.contains("FAILED") == true)

        model.append([.say("Fixing."), .write("documents/main.loom") { $0.replacingOccurrences(of: #"Header(text: "BrokenTitle")"#, with: #"Header(text: "Unread")"#) }])
        workbench.bubble.setPrompt("Fix this failing test"); workbench.bubble.trigger("send")
        XCTAssertTrue(waitUntil(15) { !workbench.session.isBusy && !workbench.session.streamer.isStreaming })
        XCTAssertTrue(model.requests.first?.prompt.contains("FAILED") == true)
        XCTAssertTrue(editor.source.contains(#"Header(text: "Unread")"#))

        workbench.bubble.detach()
        XCTAssertNil(workbench.session.attachedContext)
    }
}
