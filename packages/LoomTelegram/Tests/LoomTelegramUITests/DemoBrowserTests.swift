import AppKit
import XCTest
import LoomCompiler
@_spi(LoomTools) import LoomCore
import LoomTelegram
@_spi(LoomTools) import LoomUI
@testable import LoomTools
import LoomCore
import LoomGalleryDemos

final class DemoBrowserTests: XCTestCase {

    override func invokeTest() {
        LoomHostProfile.current = .telegram
        super.invokeTest()
    }
    override class func setUp() {
        super.setUp()
        _ = NSApplication.shared
        LoomCompilation.useInProcessCompiler()
    }

    private func waitFor(_ predicate: () -> Bool, file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(3)
        while !predicate() && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.004))
        }
        XCTAssertTrue(predicate(), file: file, line: line)
    }

    private func window(_ view: NSView) -> NSWindow {
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        return window
    }

    func testFirstGalleryEditorIsVisibleWhileItsPreviewCompiles() {
        let original = LoomCompilation.compile
        defer { LoomCompilation.compile = original }
        let started = expectation(description: "Layout compilation started")
        let release = DispatchSemaphore(value: 0)
        LoomCompilation.compile = { source, prelude, libraries, trust in
            started.fulfill()
            _ = release.wait(timeout: .now() + 5)
            return try original(source, prelude, libraries, trust)
        }
        let items = LoomGallery.browserItems(context: {
            var context = LoomUIContext(theme: .light, localize: { $0 })
            context.libraries = LoomTelegramLibraries.registry()
            return context
        }, prelude: LoomPrelude.telegram, completion: LoomCompletionData())
        let browser = LoomEditorBrowserView(items: items)
        let window = window(browser)
        defer { window.close() }
        var opened: [String] = []
        browser.onSelect = { opened.append($0.title) }
        wait(for: [started], timeout: 3)
        let editor = browser.editor
        XCTAssertEqual(editor?.title, "Demo · Layout")
        XCTAssertEqual(editor?.isHidden, false)
        XCTAssertNil(editor?.preview)
        XCTAssertTrue(opened.isEmpty)
        release.signal()
        waitFor { browser.editor?.preview != nil }
        XCTAssertTrue(browser.editor === editor)
        XCTAssertEqual(opened, ["Layout"])
    }

    func testLatestSelectionWinsAndCompileRunsOffMain() throws {
        let original = LoomCompilation.compile
        defer { LoomCompilation.compile = original }
        let compiled = expectation(description: "blocked compile entered")
        let release = DispatchSemaphore(value: 0)
        LoomCompilation.compile = { source, prelude, libraries, trust in
            XCTAssertFalse(Thread.isMainThread)
            if source.contains("blocked") {
                compiled.fulfill()
                _ = release.wait(timeout: .now() + 3)
            }
            return try original(source, prelude, libraries, trust)
        }
        var opens: [String] = []
        let items = ["ready", "blocked", "last"].map { name in
            LoomEditorBrowserItem(title: name) {
                opens.append(name)
                return LoomEditorConfiguration(title: name, source: "Text(\"\(name)\")", context: LoomUIContext(theme: .light, localize: { $0 }))
            }
        }
        let browser = LoomEditorBrowserView(items: items)
        let window = window(browser)
        defer { window.close() }
        waitFor { browser.editor?.preview != nil }
        let prior = try XCTUnwrap(browser.editor?.preview)
        browser.select(1)
        wait(for: [compiled], timeout: 2)
        XCTAssertTrue(browser.editor?.preview === prior)
        browser.select(2)
        XCTAssertTrue(browser.editor?.preview === prior)
        release.signal()
        waitFor { browser.editor?.title == "last" }
        XCTAssertEqual(opens, ["ready", "blocked", "last"])
    }

    func testWarmPreviewKeepsRuntimeAndDraftInvalidatesCompiledDocument() throws {
        let original = LoomCompilation.compile
        defer { LoomCompilation.compile = original }
        let lock = NSLock()
        var compileCount: [String: Int] = [:]
        LoomCompilation.compile = { source, prelude, libraries, trust in
            lock.lock()
            compileCount[source, default: 0] += 1
            lock.unlock()
            return try original(source, prelude, libraries, trust)
        }
        let items = (0..<3).map { i in
            LoomEditorBrowserItem(title: "\(i)") {
                return LoomEditorConfiguration(title: "\(i)", source: "state count = 0\nText(\"page \(i)\").id(\"readout\")",
                                               context: LoomUIContext(theme: .light, localize: { $0 }))
            }
        }
        let browser = LoomEditorBrowserView(items: items, warmCapacity: 2)
        let window = window(browser)
        defer { window.close() }
        waitFor { browser.editor?.preview != nil }
        var runtime: LoomRuntime? = try XCTUnwrap(browser.editor?.preview?.runtime)
        runtime?.set("count", .int(41))
        browser.select(1)
        waitFor { browser.editor?.title == "1" }
        browser.select(0)
        XCTAssertTrue(browser.editor?.preview?.runtime === runtime)
        XCTAssertEqual(browser.editor?.preview?.runtime.value(of: "count"), .int(41))

        weak let editor = browser.editor
        weak let preview = editor?.preview
        let old = try XCTUnwrap(editor?.source)
        let edit = (old as NSString).range(of: "page 0")
        editor?.select(edit)
        editor?.type("updated")
        waitFor { browser.editor?.compilation?.source.contains("updated") == true }
        runtime = nil

        browser.select(2)
        waitFor { browser.editor?.title == "2" }
        browser.select(1)
        waitFor { browser.editor?.title == "1" }
        XCTAssertFalse(browser.subviews.flatMap(\.subviews).contains { $0 === editor })
        XCTAssertFalse(browser.editor === editor)
        browser.select(0)
        waitFor { browser.editor?.title == "0" }
        XCTAssertTrue(browser.editor?.source.contains("updated") == true)
        XCTAssertEqual(browser.editor?.preview?.element(id: "readout")?.style.text, "updated")
        let edited = try XCTUnwrap(browser.editor?.source)
        lock.lock()
        let counts = compileCount
        lock.unlock()
        XCTAssertEqual(counts[old], 1)
        XCTAssertEqual(counts[edited], 1)
        XCTAssertFalse(browser.editor?.preview === preview)
    }

    func testFailedEditKeepsLastWorkingPreview() throws {
        let configuration = LoomEditorConfiguration(title: "working", source: "Text(\"working\")", context: LoomUIContext(theme: .light, localize: { $0 }))
        let browser = LoomEditorBrowserView(items: [.init(title: "working", make: { configuration })])
        let window = window(browser)
        defer { window.close() }
        waitFor { browser.editor?.preview != nil }
        let editor = try XCTUnwrap(browser.editor)
        let original = try XCTUnwrap(editor.preview?.runtime)
        editor.select((editor.source as NSString).range(of: "Text"))
        editor.type("NoSuchView")
        waitFor { editor.errorText != nil }
        XCTAssertTrue(editor.preview?.runtime === original)
        editor.select((editor.source as NSString).range(of: "NoSuchView"))
        editor.type("Text")
        waitFor { editor.errorText == nil }
        XCTAssertTrue(editor.preview?.runtime === original)
    }

#if DEBUG
    func testCheckoutEditRefreshesOpenPreviewAndInvalidatesEvictedCompilation() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("loom-demo-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let sources = root.appendingPathComponent("packages/Demo/Sources/Demo")
        try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
        let file = sources.appendingPathComponent("demo.loom")
        let preludeFile = root.appendingPathComponent(LoomPrelude.repositoryPath)
        try FileManager.default.createDirectory(at: preludeFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        let firstPrelude = "component Label() { Text(\"before\").id(\"prelude\") }"
        let nextPrelude = firstPrelude.replacingOccurrences(of: "before", with: "after")
        try firstPrelude.write(to: preludeFile, atomically: true, encoding: .utf8)
        let original = "state count = 0\nVStack { Label()\nText(\"original\").id(\"readout\") }"
        let updated = original.replacingOccurrences(of: "original", with: "updated")
        try original.write(to: file, atomically: true, encoding: .utf8)
        let registry = LoomLiveRegistry(root: root, prelude: firstPrelude, preludePath: LoomPrelude.repositoryPath, libraries: .standard, readPrelude: {
            try? String(contentsOf: preludeFile, encoding: .utf8)
        })
        waitFor { registry.checkoutSource(for: "demo") == original }
        let context = LoomUIContext(theme: .light, localize: { $0 })
        let items: [LoomEditorBrowserItem] = [
            .init(title: "Checkout") {
                LoomEditorConfiguration(title: "Checkout", source: registry.checkoutSource(for: "demo") ?? original, context: context, prelude: registry.prelude)
            },
            .init(title: "Other") {
                LoomEditorConfiguration(title: "Other", source: "Label()", context: context, prelude: registry.prelude)
            },
        ]
        let browser = LoomEditorBrowserView(items: items, warmCapacity: 1)
        browser.followCheckout(registry, sourceIDs: ["demo"])
        let window = window(browser)
        defer { window.close() }
        waitFor { browser.editor?.preview != nil }
        let editor = try XCTUnwrap(browser.editor)
        let preview = try XCTUnwrap(editor.preview)
        preview.runtime.set("count", .int(41))
        try updated.write(to: file, atomically: true, encoding: .utf8)
        waitFor { editor.preview?.element(id: "readout")?.style.text == "updated" }
        XCTAssertTrue(browser.editor === editor)
        XCTAssertTrue(editor.preview === preview)
        XCTAssertEqual(preview.runtime.value(of: "count"), .int(41))

        browser.select(1)
        waitFor { browser.editor?.title == "Other" }
        try nextPrelude.write(to: preludeFile, atomically: false, encoding: .utf8)
        waitFor { browser.editor?.preview?.element(id: "prelude")?.style.text == "after" }
        browser.select(0)
        waitFor { browser.editor?.preview?.element(id: "prelude")?.style.text == "after" }
        XCTAssertFalse(browser.editor === editor)
    }
#endif

    private func demo(_ id: String) throws -> (LoomEditorView, NSWindow) {
        let page = try XCTUnwrap(LoomGallery.page("tools-" + id))
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.libraries = LoomTelegramLibraries.registry()
        let editor = LoomEditorView(LoomGallery.configuration(page, context: context, prelude: LoomPrelude.telegram, completion: LoomCompletionData()))
        let window = window(editor)
        XCTAssertNil(editor.errorText, editor.errorText ?? "")
        return (editor, window)
    }

    func testInspectorAccessibilityLocaleAndBytecode() throws {
        let (inspector, inspectorWindow) = try demo("accessibility")
        defer { inspectorWindow.close() }
        let view = try XCTUnwrap(inspector.preview)
        waitFor { inspector.demoToolText.contains("Add favorite") }
        inspector.tapDemoElement("tools.ax.favorite")
        inspector.showTool(.accessibility)
        XCTAssertTrue(inspector.demoToolText.contains("Remove favorite"), inspector.demoToolText)
        let favorite = try XCTUnwrap(view.element(id: "tools.ax.favorite"))
        let frame = view.absoluteFrame(favorite)
        inspector.pick(previewPoint: CGPoint(x: frame.midX, y: frame.midY))
        XCTAssertTrue(inspector.demoToolText.contains("opacity"), inspector.demoToolText)
        inspector.showTool(.bytecode)
        XCTAssertTrue(inspector.demoToolText.contains("expression #"))
        let encoded = try XCTUnwrap(inspector.compilation?.bytes)
        XCTAssertEqual(try Document(data: encoded), view.runtime.document)

        let (presentation, presentationWindow) = try demo("preview")
        defer { presentationWindow.close() }
        presentation.setDemoLocale(2)
        presentation.preview?.updateNow()
        XCTAssertEqual(presentation.preview?.element(id: "tools.localized")?.style.text, "Willkommen in Loom")
        presentation.setDemoLocalizationKeys(true)
        presentation.preview?.updateNow()
        XCTAssertEqual(presentation.preview?.element(id: "tools.localized")?.style.text, "⟦LoomDemo.Tools.Localized⟧")
        presentation.toggleDemoDirection()
        presentation.setDemoRasterScale(1)
        XCTAssertEqual(presentation.preview?.userInterfaceLayoutDirection, .rightToLeft)
        XCTAssertEqual(presentation.preview?.layoutEngine.scale, 1)
    }

    func testDiagnosticsSnapshotsAndTaskPane() throws {
        let (diagnostics, window) = try demo("diagnostics")
        defer { window.close() }
        XCTAssertTrue(diagnostics.demoToolText.contains("Quick fix available"), diagnostics.demoToolText)
        XCTAssertTrue(diagnostics.applyDemoQuickFix())
        waitFor { diagnostics.demoToolText == "No compiler diagnostics" }
        XCTAssertTrue(diagnostics.source.contains(".margin(8)"))

        let (snapshots, snapshotsWindow) = try demo("snapshots")
        defer { snapshotsWindow.close() }
        snapshots.captureDemoSnapshot()
        snapshots.setDemoGolden()
        snapshots.compareDemoSnapshot()
        XCTAssertTrue(snapshots.demoToolText.hasPrefix("0 / "), snapshots.demoToolText)
        snapshots.tapDemoElement("tools.snapshot.toggle")
        snapshots.captureDemoSnapshot()
        snapshots.compareDemoSnapshot()
        XCTAssertFalse(snapshots.demoToolText.hasPrefix("0 / "), snapshots.demoToolText)
        XCTAssertTrue(snapshots.demoToolText.contains("pixels differ"), snapshots.demoToolText)

        let (tasks, tasksWindow) = try demo("tasks")
        defer { tasksWindow.close() }
        tasks.tapDemoElement("tools.timer")
        tasks.tapDemoElement("tools.await")
        waitFor { tasks.demoToolText.contains("1 scheduled timers · 1 pending awaits") }
        tasks.preview?.runtime.cancelScheduledActions()
        tasks.preview?.cancelPendingAwaits()
        waitFor { tasks.demoToolText.contains("0 scheduled timers · 0 pending awaits") }
    }

    func testRecordReplayAndExportedFlow() throws {
        let (editor, window) = try demo("replay")
        defer { window.close() }
        editor.startDemoRecording()
        editor.tapDemoElement("tools.increment")
        editor.tapDemoElement("tools.increment")
        editor.stopDemoRecording()
        XCTAssertEqual(editor.preview?.runtime.value(of: "count"), .int(2))
        editor.showTool(.events)
        XCTAssertTrue(editor.demoToolText.contains("incremented(2)"), editor.demoToolText)
        editor.showTool(.journal)
        XCTAssertTrue(editor.demoToolText.contains("state  count"), editor.demoToolText)
        editor.showTool(.replay)
        editor.tapDemoElement("tools.clear")
        editor.playDemoRecording()
        XCTAssertEqual(editor.preview?.runtime.value(of: "count"), .int(2))
        XCTAssertTrue(editor.demoToolText.contains("Replay finished"), editor.demoToolText)

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try editor.source.write(to: directory.appendingPathComponent("preview.loom"), atomically: true, encoding: .utf8)
        let file = directory.appendingPathComponent("preview.test.loom")
        try XCTUnwrap(editor.demoRecordedTest).write(to: file, atomically: true, encoding: .utf8)
        let results = try LoomDeveloperTools().test(file)
        XCTAssertEqual(results.passed, 1, "\(results.tests)")
    }
    func testStoreSourceAndConsolePanes() throws {
        var entries: [String: Value] = [:]
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.libraries = LoomTelegramLibraries.registry()
        let page = try XCTUnwrap(LoomGallery.page("tools-sources"))
        var config = LoomGallery.configuration(page, context: context, prelude: LoomPrelude.telegram, completion: LoomCompletionData())
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let host = LoomDirectoryHost(bundled: { [:] }, overrides: directory, renderDirectory: directory, prelude: nil, context: { context })
        let agent = LoomAgentTools(host: host)
        config.demoTools?.agent = { agent }
        config.demoTools?.store = LoomDemoStore(read: { entries }, write: { entries[$0] = $1 })
        let editor = LoomEditorView(config)
        let window = window(editor)
        defer { window.close() }
        waitFor { editor.demoToolText.contains("Effective interval 500 ms") }
        editor.tapDemoElement("tools.source.rate")
        waitFor { editor.demoToolText.contains("Effective interval 1000 ms") }
        XCTAssertTrue(editor.demoToolText.contains("last"), editor.demoToolText)
        editor.showTool(.store)
        try editor.writeDemoStore("tools.count", json: "42")
        XCTAssertEqual(entries["tools.count"], .int(42))
        XCTAssertTrue(editor.demoToolText.contains("tools.count  =  42"))
        try editor.writeDemoStore("tools.count", json: nil)
        XCTAssertEqual(editor.demoToolText, "No stored keys")
        editor.showTool(.agent)
        editor.runDemoAgent("loom_docs", arguments: "{}")
        XCTAssertTrue(editor.demoToolText.contains("\"ok\" : true"), editor.demoToolText)
        editor.runDemoAgent("loom_docs", arguments: "[]")
        XCTAssertEqual(editor.demoToolText, "Arguments must be a JSON object")
    }
}
