import AppKit
import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram
@testable import LoomUI
@testable import LoomTools

final class EditorRedesignUITests: XCTestCase {

    override func invokeTest() {
        LoomHostProfile.current = .telegram
        super.invokeTest()
    }
    override class func setUp() {
        super.setUp()
        _ = NSApplication.shared
        LoomCompilation.useInProcessCompiler()
    }

    private func isolatedStore() -> (LoomEditorLayoutStore, String) {
        let suite = "LoomEditorRedesignTest.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return (LoomEditorLayoutStore(defaults: defaults, prefix: "test."), suite)
    }

    private func waitFor(_ predicate: () -> Bool, timeout: TimeInterval = 4, file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(timeout)
        while !predicate() && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.005))
        }
        XCTAssertTrue(predicate(), file: file, line: line)
    }

    private func keyEvent(_ char: String, modifiers: NSEvent.ModifierFlags, keyCode: UInt16 = 0) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: 0, context: nil, characters: char, charactersIgnoringModifiers: char, isARepeat: false, keyCode: keyCode)!
    }

    private func sampleItems() -> [LoomEditorBrowserItem] {
        let context = LoomUIContext(theme: .light, localize: { $0 })
        return [
            LoomEditorBrowserItem(title: "Alpha Screen", subtitle: "Counter and toggle", section: "Basics") {
                LoomEditorConfiguration(title: "Alpha Screen", source: """
                state on = true
                VStack(spacing: 8) {
                    Text("Alpha").font(.title).color(.accent).id("title")
                    Toggle(isOn: $on).id("toggle")
                    Button("Go") { emit("go") }.id("go")
                }
                """, context: context, themes: [("Day", .light), ("Night", .dark)])
            },
            LoomEditorBrowserItem(
                title: "Beta Plugin",
                subtitle: "Unread badge panel",
                section: "Plugins",
                pluginID: "assistant.beta",
                pluginContext: { "[Attached Loom plugin]\nManifest: plugin.json\nFiles: documents/main.loom, plugin.json" }
            ) {
                LoomEditorConfiguration(title: "Beta Plugin", source: """
                state count = 2
                VStack(spacing: 6) {
                    Text("Beta \\(count)").color(.blue).id("beta")
                }
                """, context: context, themes: [("Day", .light), ("Night", .dark)])
            },
            LoomEditorBrowserItem(title: "Gamma Project", subtitle: "Settings sheet", section: "Projects") {
                LoomEditorConfiguration(title: "Gamma Project", source: """
                VStack { Text("Gamma").id("gamma") }
                """, context: context, themes: [("Day", .light), ("Night", .dark)])
            },
        ]
    }

    func testUnifiedHeaderAndTelegramSidebarRowsSearchAndHoverSelection() throws {
        let (store, _) = isolatedStore()
        let browser = LoomEditorBrowserView(items: sampleItems(), selected: 0, frame: NSRect(x: 0, y: 0, width: 1360, height: 820), warmCapacity: 4, layoutStore: store)
        let window = NSWindow(contentRect: browser.frame, styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        LoomEditorWindowStyle.configure(window)
        window.isReleasedWhenClosed = false
        window.contentView = browser
        window.contentView?.layoutSubtreeIfNeeded()
        defer { browser.releaseAllEditors(); window.close() }
        waitFor { browser.editor?.preview != nil }

        XCTAssertTrue(window.styleMask.contains(.fullSizeContentView))
        XCTAssertTrue(window.titlebarAppearsTransparent)
        XCTAssertEqual(window.titleVisibility, .hidden)

        XCTAssertEqual(browser.sidebarRowHeight(forItemIndex: 0), 44)
        XCTAssertEqual(browser.sidebarRowHeight(forItemIndex: 1), 32)
        XCTAssertTrue(browser.sidebarRowShowsSecondaryText(forItemIndex: 0))
        XCTAssertFalse(browser.sidebarRowShowsSecondaryText(forItemIndex: 1))

        let betaRow = 3
        browser.setHoveredSidebarRow(betaRow)
        XCTAssertEqual(browser.hoveredSidebarRow, betaRow)
        XCTAssertEqual(browser.sidebarRowHeight(forItemIndex: 1), 32)
        XCTAssertTrue(browser.sidebarRowShowsSecondaryText(forItemIndex: 1))

        browser.setHoveredSidebarRow(nil)
        XCTAssertNil(browser.hoveredSidebarRow)

        browser.setFilterQuery("Beta")
        XCTAssertEqual(browser.filterQuery, "Beta")
        XCTAssertNotNil(browser.sidebarRowRectInWindow(forItemIndex: 1))
        XCTAssertNil(browser.sidebarRowRectInWindow(forItemIndex: 0))

        browser.setFilterQuery("")
        XCTAssertEqual(browser.filterQuery, "")
        XCTAssertNotNil(browser.sidebarRowRectInWindow(forItemIndex: 0))
    }

    func testKeyboardShortcutsDriveQuickOpenPaletteSidebarPanelTestsCommentFocusAssistantAndCloseTab() throws {
        let (store, _) = isolatedStore()
        let browser = LoomEditorBrowserView(items: sampleItems(), selected: 0, frame: NSRect(x: 0, y: 0, width: 1360, height: 820), warmCapacity: 4, layoutStore: store)
        let window = NSWindow(contentRect: browser.frame, styleMask: [.titled, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        LoomEditorWindowStyle.configure(window)
        window.isReleasedWhenClosed = false
        window.contentView = browser
        defer { browser.releaseAllEditors(); window.close() }
        waitFor { browser.editor?.preview != nil }

        let firstEditor = try XCTUnwrap(browser.editor)
        XCTAssertTrue(browser.isSidebarVisible)
        XCTAssertTrue(browser.performKeyEquivalent(with: keyEvent("b", modifiers: .command)))
        XCTAssertFalse(browser.isSidebarVisible)
        XCTAssertTrue(browser.performKeyEquivalent(with: keyEvent("b", modifiers: .command)))
        XCTAssertTrue(browser.isSidebarVisible)

        XCTAssertTrue(firstEditor.isBottomPanelVisible)
        XCTAssertTrue(firstEditor.handleShortcut(keyEvent("j", modifiers: .command)))
        XCTAssertFalse(firstEditor.isBottomPanelVisible)
        XCTAssertTrue(firstEditor.handleShortcut(keyEvent("j", modifiers: .command)))
        XCTAssertTrue(firstEditor.isBottomPanelVisible)

        XCTAssertTrue(firstEditor.handleShortcut(keyEvent("r", modifiers: .command)))
        XCTAssertEqual(firstEditor.selectedBottomTab, "tests")
        XCTAssertFalse(firstEditor.testResults.isEmpty)
        XCTAssertTrue(firstEditor.testResults.allSatisfy(\.passed))

        firstEditor.select(NSRange(location: 0, length: 0))
        XCTAssertTrue(firstEditor.handleShortcut(keyEvent("/", modifiers: .command)))
        XCTAssertTrue(firstEditor.source.hasPrefix("// state on = true"))
        XCTAssertTrue(firstEditor.handleShortcut(keyEvent("/", modifiers: .command)))
        XCTAssertTrue(firstEditor.source.hasPrefix("state on = true"))

        XCTAssertTrue(firstEditor.handleShortcut(keyEvent("=", modifiers: .command)))
        XCTAssertEqual(firstEditor.previewZoom, 1.25, accuracy: 0.01)
        XCTAssertTrue(firstEditor.handleShortcut(keyEvent("0", modifiers: .command)))
        XCTAssertEqual(firstEditor.previewZoom, 1.0, accuracy: 0.01)

        XCTAssertTrue(firstEditor.handleShortcut(keyEvent("p", modifiers: [.command, .shift])))
        XCTAssertTrue(firstEditor.isCommandPaletteVisible)
        firstEditor.filterCommandPalette("Minimap")
        XCTAssertEqual(firstEditor.confirmCommandPalette(), "toggle.minimap")
        XCTAssertFalse(firstEditor.isCommandPaletteVisible)
        XCTAssertTrue(firstEditor.isMinimapVisible)

        var invokedTarget: AssistantDropTarget?
        firstEditor.onInvokeAssistant = { _, target in
            invokedTarget = target
        }
        XCTAssertTrue(firstEditor.handleShortcut(keyEvent("k", modifiers: .command)))
        XCTAssertNotNil(invokedTarget)
        XCTAssertEqual(invokedTarget?.zone, .editor)
        XCTAssertTrue(invokedTarget?.chipTitle.hasPrefix("Working with: ") == true)

        let pluginPanel = NSView(frame: NSRect(x: 0, y: 0, width: 340, height: 220))
        firstEditor.setPluginPanel(pluginPanel)
        firstEditor.openPluginPanel()
        XCTAssertEqual(firstEditor.selectedBottomTab, "plugin")
        XCTAssertTrue(pluginPanel.superview === firstEditor.pluginBottomContainer)

        XCTAssertTrue(firstEditor.handleShortcut(keyEvent("f", modifiers: [.command, .shift])))
        XCTAssertTrue(firstEditor.isFocusMode)
        XCTAssertFalse(browser.isSidebarVisible)
        XCTAssertFalse(firstEditor.isBottomPanelVisible)
        XCTAssertTrue(firstEditor.handleShortcut(keyEvent("f", modifiers: [.command, .shift])))
        XCTAssertFalse(firstEditor.isFocusMode)
        XCTAssertTrue(browser.isSidebarVisible)
        XCTAssertTrue(firstEditor.isBottomPanelVisible)

        XCTAssertTrue(browser.performKeyEquivalent(with: keyEvent("p", modifiers: .command)))
        XCTAssertTrue(browser.isQuickOpenVisible)
        browser.filterQuickOpen("Beta")
        XCTAssertEqual(browser.confirmQuickOpen(), 1)
        XCTAssertFalse(browser.isQuickOpenVisible)
        waitFor { browser.editor?.title == "Beta Plugin" }
        XCTAssertEqual(browser.openTabs, [0, 1])

        XCTAssertTrue(browser.performKeyEquivalent(with: keyEvent("w", modifiers: .command)))
        XCTAssertEqual(browser.openTabs, [0])
        waitFor { browser.editor?.title == "Alpha Screen" }
    }

    func testLayoutPersistenceRestoresSplitsCollapsedStatesMinimapPresetAndZoom() throws {
        let (store, _) = isolatedStore()
        store.sidebarWidth = 288
        store.editorFraction = 0.56
        store.bottomPanelHeight = 260

        do {
            let browser = LoomEditorBrowserView(items: sampleItems(), selected: 0, frame: NSRect(x: 0, y: 0, width: 1360, height: 820), layoutStore: store)
            let window = NSWindow(contentRect: browser.frame, styleMask: [.titled, .resizable], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = browser
            defer { browser.releaseAllEditors(); window.close() }
            waitFor { browser.editor?.preview != nil }
            let editor = try XCTUnwrap(browser.editor)
            browser.setSidebarVisible(false)
            editor.setBottomPanelVisible(false)
            editor.selectBottomTab("diagnostics", revealPanel: false)
            editor.setMinimapVisible(true)
            editor.selectPreviewPreset(.floatingPanel)
            editor.setPreviewZoom(1.5)
        }

        let restoredBrowser = LoomEditorBrowserView(items: sampleItems(), selected: 0, frame: NSRect(x: 0, y: 0, width: 1360, height: 820), layoutStore: store)
        let restoredWindow = NSWindow(contentRect: restoredBrowser.frame, styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        restoredWindow.isReleasedWhenClosed = false
        restoredWindow.contentView = restoredBrowser
        defer { restoredBrowser.releaseAllEditors(); restoredWindow.close() }
        waitFor { restoredBrowser.editor?.preview != nil }
        let restoredEditor = try XCTUnwrap(restoredBrowser.editor)

        XCTAssertFalse(restoredBrowser.isSidebarVisible)
        XCTAssertFalse(restoredEditor.isBottomPanelVisible)
        XCTAssertEqual(restoredEditor.selectedBottomTab, "diagnostics")
        XCTAssertTrue(restoredEditor.isMinimapVisible)
        XCTAssertEqual(restoredEditor.previewPreset, .floatingPanel)
        XCTAssertEqual(restoredEditor.previewZoom, 1.5, accuracy: 0.01)
        XCTAssertEqual(store.sidebarWidth, 288, accuracy: 1)
        XCTAssertEqual(store.editorFraction, 0.56, accuracy: 0.01)
        XCTAssertEqual(store.bottomPanelHeight, 260, accuracy: 1)
    }

    func testAssistantContextResolverDetectsEditorPreviewElementSidebarPluginAndFailingTest() throws {
        let (store, _) = isolatedStore()
        let browser = LoomEditorBrowserView(items: sampleItems(), selected: 0, frame: NSRect(x: 0, y: 0, width: 1360, height: 820), layoutStore: store)
        let window = NSWindow(contentRect: browser.frame, styleMask: [.titled, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        LoomEditorWindowStyle.configure(window)
        window.isReleasedWhenClosed = false
        window.contentView = browser
        window.contentView?.layoutSubtreeIfNeeded()
        defer { browser.releaseAllEditors(); window.close() }
        waitFor { browser.editor?.preview != nil }

        let editor = try XCTUnwrap(browser.editor)
        editor.layoutSubtreeIfNeeded()
        editor.preview?.updateNow()

        let pluginRowRect = try XCTUnwrap(browser.sidebarRowRectInWindow(forItemIndex: 1))
        let pluginTarget = try XCTUnwrap(AssistantContextResolver.resolve(in: window, atWindowPoint: NSPoint(x: pluginRowRect.midX, y: pluginRowRect.midY)))
        XCTAssertEqual(pluginTarget.zone, .sidebarPlugin)
        XCTAssertEqual(pluginTarget.chipTitle, "Working with: Plugin · Beta Plugin")
        XCTAssertEqual(pluginTarget.metadata["pluginId"], "assistant.beta")
        XCTAssertTrue(pluginTarget.contextSummary()?.contains("plugin.json") == true)

        let selRange = (editor.source as NSString).range(of: "Text(\"Alpha\")")
        editor.select(selRange)
        let editorPoint = try XCTUnwrap(editor.zoneCenterInWindow(for: .editor))
        let editorTarget = try XCTUnwrap(AssistantContextResolver.resolve(in: window, atWindowPoint: editorPoint))
        XCTAssertEqual(editorTarget.zone, .editor)
        XCTAssertTrue(editorTarget.chipTitle.hasPrefix("Working with: "))
        XCTAssertTrue(editorTarget.contextSummary()?.contains("Text(\"Alpha\")") == true)

        let previewPoint = try XCTUnwrap(editor.zoneCenterInWindow(for: .previewElement, index: 0))
        let previewTarget = try XCTUnwrap(AssistantContextResolver.resolve(in: window, atWindowPoint: previewPoint))
        XCTAssertEqual(previewTarget.zone, .previewElement)
        XCTAssertNotNil(previewTarget.metadata["lineStart"])
        XCTAssertTrue(previewTarget.contextSummary()?.contains("Source range:") == true)

        editor.setBottomPanelVisible(true, animated: false)
        editor.selectBottomTab("tests", revealPanel: true)
        editor.updateTestResults([
            LoomEditorTestResult(name: "shows unread badge", passed: false, location: "tests/main.test.loom:12", error: "expected \"Unread\" got \"Wrong\"")
        ], summary: "0/1 passed", running: false)
        editor.layoutSubtreeIfNeeded()
        let testPoint = try XCTUnwrap(editor.zoneCenterInWindow(for: .testResult, index: 0))
        let testTarget = try XCTUnwrap(AssistantContextResolver.resolve(in: window, atWindowPoint: testPoint))
        XCTAssertEqual(testTarget.zone, .testResult)
        XCTAssertEqual(testTarget.chipTitle, "Working with: Failed · shows unread badge")
        XCTAssertTrue(testTarget.contextSummary()?.contains("expected \"Unread\" got \"Wrong\"") == true)
    }

    func testInspectorBidirectionalSyncWorksAtDefaultZoomScaledZoomAndDeviceFrame() throws {
        let (store, _) = isolatedStore()
        var config = LoomEditorConfiguration(title: "Sync", source: """
        state on = true
        VStack(spacing: 8) {
            Text("Heading").font(.title).id("heading")
            Toggle(isOn: $on).id("toggle")
            Button("Action") { emit("act") }.id("btn")
        }.padding(12)
        """, context: LoomUIContext(theme: .light, localize: { $0 }), themes: [("Day", .light), ("Night", .dark)])
        config.layoutStore = store
        let editor = LoomEditorView(config, frame: NSRect(x: 0, y: 0, width: 1260, height: 760))
        let window = NSWindow(contentRect: editor.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = editor
        defer { editor.releasePreviewRuntime(); window.close() }
        let preview = try XCTUnwrap(editor.preview)

        editor.setInspecting(true)
        XCTAssertTrue(editor.isInspecting)

        let button = try XCTUnwrap(preview.element(id: "btn"))
        let btnFrame = preview.renderedFrame(button)
        editor.hover(previewPoint: CGPoint(x: btnFrame.midX, y: btnFrame.midY))
        editor.pick(previewPoint: CGPoint(x: btnFrame.midX, y: btnFrame.midY))
        XCTAssertEqual(editor.selectedCode, "Button")
        XCTAssertTrue(editor.treeSelection === button)

        editor.selectPreviewPreset(.floatingPanel)
        editor.setPreviewZoom(1.5)
        editor.layoutSubtreeIfNeeded()
        preview.updateNow()
        let toggle = try XCTUnwrap(preview.element(id: "toggle"))
        let togFrame = preview.renderedFrame(toggle)
        editor.pick(previewPoint: CGPoint(x: togFrame.midX, y: togFrame.midY))
        XCTAssertEqual(editor.selectedCode, "Toggle")
        XCTAssertTrue(editor.treeSelection === toggle)

        let headingRange = (editor.source as NSString).range(of: "Text(\"Heading\")")
        editor.select(NSRange(location: headingRange.location + 2, length: 0))
        XCTAssertFalse(editor.outlinedNodes.isEmpty)
    }

    func testClosedTabsReleasePreviewRuntimesImmediately() throws {
        let (store, _) = isolatedStore()
        weak var weakEditor: LoomEditorView?
        weak var weakPreview: LoomView?
        weak var weakRuntime: LoomRuntime?

        let browser = LoomEditorBrowserView(items: sampleItems(), selected: 0, frame: NSRect(x: 0, y: 0, width: 1320, height: 780), warmCapacity: 4, layoutStore: store)
        let window = NSWindow(contentRect: browser.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = browser
        defer { browser.releaseAllEditors(); window.close() }
        waitFor { browser.editor?.preview != nil }

        autoreleasepool {
            browser.select(1)
            waitFor { browser.editor?.title == "Beta Plugin" && browser.editor?.preview != nil }
            weakEditor = browser.editor
            weakPreview = browser.editor?.preview
            weakRuntime = browser.editor?.preview?.runtime
            XCTAssertNotNil(weakEditor)
            XCTAssertNotNil(weakPreview)
            XCTAssertNotNil(weakRuntime)

            browser.select(2)
            waitFor { browser.editor?.title == "Gamma Project" && browser.editor?.preview != nil }
            XCTAssertEqual(browser.openTabs, [0, 1, 2])

            browser.closeTab(at: 1)
            XCTAssertEqual(browser.openTabs, [0, 2])
        }

        for _ in 0..<8 {
            autoreleasepool { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        }
        XCTAssertNil(weakEditor, "closed tab LoomEditorView must be released")
        XCTAssertNil(weakPreview, "closed tab LoomView must be released")
        XCTAssertNil(weakRuntime, "closed tab LoomRuntime must be released")
    }

    func testDiagnosticsMarksSquigglesAndAccessibilityIdentifiers() throws {
        let (store, _) = isolatedStore()
        var config = LoomEditorConfiguration(title: "Diag", source: """
        VStack {
            Text("Warn").frame(width: 200).padding(8)
        }
        """, context: LoomUIContext(theme: .light, localize: { $0 }))
        config.layoutStore = store
        let editor = LoomEditorView(config, frame: NSRect(x: 0, y: 0, width: 1200, height: 740))
        let window = NSWindow(contentRect: editor.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = editor
        defer { editor.releasePreviewRuntime(); window.close() }

        XCTAssertEqual(editor.codeView.diagnosticMarks.count, 1)
        XCTAssertEqual(editor.codeView.diagnosticMarks.first?.line, 2)
        XCTAssertEqual(editor.codeView.diagnosticMarks.first?.isError, false)
        XCTAssertEqual(editor.codeView.diagnosticMarks.first?.hasQuickFix, true)
        XCTAssertEqual(editor.codeView.accessibilityIdentifier(), "editor.code")
        XCTAssertEqual(editor.codeView.accessibilityLabel(), "Loom code editor")

        editor.setSource("VStack {\n    Txt(\"Broken\")\n}")
        editor.compileNow()
        XCTAssertEqual(editor.codeView.diagnosticMarks.first?.isError, true)
        XCTAssertEqual(editor.codeView.diagnosticMarks.first?.line, 2)
    }
}
