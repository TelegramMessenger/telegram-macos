import AppKit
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

    private final class SimulatedBubbleDragger {
        private(set) var hoveredTarget: AssistantDropTarget?
        private(set) var attachedTarget: AssistantDropTarget?
        private(set) weak var dockedWindow: NSWindow?
        var isFreeFloating: Bool { dockedWindow == nil }

        func drag(over window: NSWindow?, atWindowPoint point: NSPoint) -> AssistantDropTarget? {
            guard let window else {
                hoveredTarget = nil
                return nil
            }
            hoveredTarget = AssistantContextResolver.resolve(in: window, atWindowPoint: point)
            return hoveredTarget
        }

        @discardableResult
        func drop(into workbench: StudioWorkbench, editor: LoomEditorView) -> AssistantDropTarget? {
            guard let target = hoveredTarget else {
                dockedWindow = nil
                return nil
            }
            hoveredTarget = nil
            attachedTarget = target
            dockedWindow = target.window
            workbench.session.attachContext(target)
            workbench.bubble.open(in: editor, target: target)
            return target
        }

        func detach(from workbench: StudioWorkbench) {
            hoveredTarget = nil
            attachedTarget = nil
            dockedWindow = nil
            workbench.bubble.detach()
        }
    }

    func testDragAndDropAcrossEveryDeveloperWindowZoneSetsExactContextChipAndRunsScriptedTurn() throws {
        ok(agent.perform("addon_new", ["kind": "panel", "name": "Unread", "id": "assistant.unread"]))
        let model = StudioScriptedModel(turns: [], tick: 0.001)
        model.charactersPerTick = 40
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
        let store = LoomEditorLayoutStore(defaults: defaults, prefix: "drop.")

        let pluginIdx = try XCTUnwrap(items.firstIndex { $0.pluginID == "assistant.unread" })
        let browser = LoomEditorBrowserView(items: items, selected: pluginIdx, frame: NSRect(x: 0, y: 0, width: 1380, height: 840), layoutStore: store)
        let window = NSWindow(contentRect: browser.frame, styleMask: [.titled, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        LoomEditorWindowStyle.configure(window)
        window.isReleasedWhenClosed = false
        window.contentView = browser
        window.contentView?.layoutSubtreeIfNeeded()
        defer {
            activeWorkbench?.session.stop()
            browser.releaseAllEditors()
            window.close()
        }

        XCTAssertTrue(waitUntil(5) { browser.editor?.preview != nil && activeWorkbench != nil })
        let editor = try XCTUnwrap(browser.editor)
        let workbench = try XCTUnwrap(activeWorkbench)
        editor.layoutSubtreeIfNeeded()
        editor.preview?.updateNow()

        let dragger = SimulatedBubbleDragger()

        let pluginRect = try XCTUnwrap(browser.sidebarRowRectInWindow(forItemIndex: pluginIdx))
        let hoveredPlugin = dragger.drag(over: window, atWindowPoint: NSPoint(x: pluginRect.midX, y: pluginRect.midY))
        XCTAssertEqual(hoveredPlugin?.zone, .sidebarPlugin)
        let droppedPlugin = dragger.drop(into: workbench, editor: editor)
        XCTAssertEqual(droppedPlugin?.zone, .sidebarPlugin)
        XCTAssertEqual(workbench.bubble.chipTitle, "Working with: Plugin · Unread")
        XCTAssertTrue(droppedPlugin?.contextSummary()?.contains("plugin.json") == true)
        XCTAssertTrue(droppedPlugin?.contextSummary()?.contains("documents/main.loom") == true)

        let selRange = (editor.source as NSString).range(of: #"Header(text: "Unread")"#)
        editor.select(selRange)
        let editorPoint = try XCTUnwrap(editor.zoneCenterInWindow(for: .editor))
        let hoveredEditor = dragger.drag(over: window, atWindowPoint: editorPoint)
        XCTAssertEqual(hoveredEditor?.zone, .editor)
        let droppedEditor = dragger.drop(into: workbench, editor: editor)
        XCTAssertEqual(droppedEditor?.zone, .editor)
        XCTAssertTrue(workbench.bubble.chipTitle.hasPrefix("Working with: "))
        XCTAssertTrue(droppedEditor?.contextSummary()?.contains(#"Header(text: "Unread")"#) == true)

        let previewPoint = try XCTUnwrap(editor.zoneCenterInWindow(for: .previewElement, index: 0))
        let hoveredPreview = dragger.drag(over: window, atWindowPoint: previewPoint)
        XCTAssertEqual(hoveredPreview?.zone, .previewElement)
        let droppedPreview = dragger.drop(into: workbench, editor: editor)
        XCTAssertEqual(droppedPreview?.zone, .previewElement)
        XCTAssertNotNil(droppedPreview?.metadata["lineStart"])
        XCTAssertTrue(droppedPreview?.contextSummary()?.contains("Source range:") == true)

        let broken = editor.source.replacingOccurrences(of: #"Header(text: "Unread")"#, with: #"Header(text: "BrokenTitle")"#)
        editor.setSource(broken)
        workbench.session.flushUserEdits()
        editor.runTests()
        XCTAssertTrue(waitUntil(10) { !workbench.session.isBusy && !editor.testResults.isEmpty })
        editor.layoutSubtreeIfNeeded()
        let failIndex = try XCTUnwrap(editor.testResults.firstIndex { !$0.passed })
        let testPoint = try XCTUnwrap(editor.zoneCenterInWindow(for: .testResult, index: failIndex))
        let hoveredTest = dragger.drag(over: window, atWindowPoint: testPoint)
        XCTAssertEqual(hoveredTest?.zone, .testResult)
        let droppedTest = dragger.drop(into: workbench, editor: editor)
        XCTAssertEqual(droppedTest?.zone, .testResult)
        XCTAssertTrue(workbench.bubble.chipTitle.hasPrefix("Working with: Failed · "))
        XCTAssertTrue(droppedTest?.contextSummary()?.contains("FAILED") == true)

        model.append([
            .say("Fixing the failing title test."),
            .write("documents/main.loom") {
                $0.replacingOccurrences(of: #"Header(text: "BrokenTitle")"#, with: #"Header(text: "Unread")"#)
            }
        ])
        workbench.bubble.send("Fix this failing test")
        XCTAssertTrue(waitUntil(15) { !workbench.session.isBusy && !workbench.session.streamer.isStreaming })
        XCTAssertTrue(model.requests.first?.prompt.contains("Attached Loom context") == true)
        XCTAssertTrue(model.requests.first?.prompt.contains("FAILED") == true)
        XCTAssertTrue(editor.source.contains(#"Header(text: "Unread")"#))

        let chipBeforeDropElsewhere = workbench.bubble.chipTitle
        XCTAssertNil(dragger.drag(over: nil, atWindowPoint: .zero))
        XCTAssertNil(dragger.drop(into: workbench, editor: editor))
        XCTAssertTrue(dragger.isFreeFloating)
        XCTAssertEqual(workbench.bubble.chipTitle, chipBeforeDropElsewhere)

        dragger.detach(from: workbench)
        XCTAssertEqual(workbench.bubble.chipTitle, "")
        XCTAssertNil(workbench.session.attachedContext)
    }
}
