import AppKit
import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram
@testable import LoomUI
@testable import LoomTools

final class EditorAutocompleteUITests: XCTestCase {

    override func invokeTest() {
        LoomHostProfile.current = .telegram
        super.invokeTest()
    }
    override class func setUp() {
        super.setUp()
        LoomCompilation.useInProcessCompiler()
    }

    private func makeTelegramLibrary() -> LoomLibrary {
        LoomLibrary(
            name: "telegram",
            summary: "Read-only TelegramEngine sources.",
            functions: [
                LoomFunction("chats.list", ["limit", "folder"], parameterTypes: ["Int", "Int"], optional: 2, kind: .source, access: .user, returnType: "[ChatSummary]", permission: "chats.read", summary: "Live list of chats."),
                LoomFunction("chats.unread", ["folder"], parameterTypes: ["Int"], optional: 1, kind: .source, access: .user, returnType: "Int", permission: "chats.read", summary: "Unread count."),
                LoomFunction("contacts.list", ["query"], parameterTypes: ["String"], optional: 1, kind: .source, access: .user, returnType: "[ContactSummary]", permission: "contacts.read", summary: "Live contacts."),
            ]
        )
    }

    private func makeEditor(_ source: String, trust: LoomTrust = .app) -> (LoomEditorView, NSWindow) {
        var context = LoomUIContext(theme: .light, localize: { $0 })
        let registry = LoomTelegramLibraries.registry()
        registry.declare(makeTelegramLibrary())
        context.libraries = registry
        var config = LoomEditorConfiguration(
            title: "Autocomplete Test",
            source: source,
            context: context,
            prelude: LoomPrelude.telegram,
            completion: LoomCompletionData(
                prelude: LoomPrelude.telegram,
                colorTokens: LoomTheme.light.colors.keys.sorted(),
                fontStyles: LoomTheme.light.fontSizes.keys.sorted(),
                images: ["next"],
                localizationKeys: ["Common.Done", "Common.Cancel"]
            )
        )
        config.trust = trust
        let editor = LoomEditorView(config, frame: NSRect(x: 0, y: 0, width: 1240, height: 760))
        let window = NSWindow(contentRect: editor.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = editor
        return (editor, window)
    }

    func testCompletionPopupDetailPaneAndGroupedRetrigger() {
        let source = """
        import telegram
        import ui
        VStack {
            Button("Menu") {
                ui.
            }
        }
        """
        let (editor, window) = makeEditor(source)
        defer { window.close() }

        let dot = (editor.source as NSString).range(of: "ui.")
        editor.select(NSRange(location: NSMaxRange(dot), length: 0))
        editor.triggerCompletion()
        XCTAssertFalse(editor.completionItems.isEmpty)
        let firstDoc = editor.completionSelectedDoc
        XCTAssertNotNil(firstDoc)
        XCTAssertEqual(firstDoc?.kind, .action)

        if editor.completionItems.count > 1 {
            editor.moveCompletion(1)
            XCTAssertNotEqual(editor.completionSelectedDoc, firstDoc)
        }

        let tgSource = "import telegram\nstate c = telegram"
        let (tgEditor, tgWindow) = makeEditor(tgSource)
        defer { tgWindow.close() }
        tgEditor.select(NSRange(location: (tgEditor.source as NSString).length, length: 0))
        tgEditor.type(".")
        XCTAssertTrue(tgEditor.completionLabels.contains("chats"))
        tgEditor.acceptCompletion()
        XCTAssertTrue(tgEditor.source.contains("telegram.chats."))
        XCTAssertTrue(tgEditor.completionLabels.contains("list"))
        XCTAssertEqual(tgEditor.completionSelectedDoc?.permission, "chats.read")
    }

    func testHoverDocPopoverAndSignatureHelp() {
        let source = """
        import store
        import telegram
        state chats = telegram.chats.list(limit: 20)
        VStack {
            SwitchRow(title: "Sync", on: true, id: "sync")
            Button("Save") {
                store.set("key", 1)
            }
        }
        """
        let (editor, window) = makeEditor(source)
        defer { window.close() }

        let hovered = editor.hoverCode(symbol: "telegram.chats.list")
        XCTAssertEqual(hovered?.qualifiedName, "telegram.chats.list")
        XCTAssertEqual(editor.hoveredDoc?.qualifiedName, "telegram.chats.list")
        editor.hideCodeHover()
        XCTAssertNil(editor.hoveredDoc)

        let callRange = (editor.source as NSString).range(of: "store.set(\"key\", ")
        editor.select(NSRange(location: NSMaxRange(callRange), length: 0))
        editor.showSignatureHelp()
        XCTAssertTrue(editor.isSignaturePopoverVisible)
        XCTAssertEqual(editor.signatureHelp?.name, "store.set")
        XCTAssertEqual(editor.signatureHelp?.activeParameter, 1)
    }

    func testJumpToDeclarationAndLibraryDocs() {
        let source = """
        import store
        state count = 0
        component Pill(text) {
            Text(text)
        }
        VStack {
            Pill(text: "Hi")
            Button("Save") { store.set("k", count) }
        }
        """
        let (editor, window) = makeEditor(source)
        defer { window.close() }

        let usage = (editor.source as NSString).range(of: "Pill(text:")
        XCTAssertTrue(editor.jumpToDefinition(at: usage.location + 1))
        XCTAssertEqual(editor.selectedCode, "Pill")
        let decl = (editor.source as NSString).range(of: "component Pill")
        XCTAssertGreaterThanOrEqual(editor.source.distance(from: editor.source.startIndex, to: editor.source.range(of: "component Pill")!.lowerBound), 0)
        XCTAssertLessThan(abs((editor.source as NSString).range(of: "Pill").location - decl.location), 20)

        XCTAssertFalse(editor.isLibraryBrowserVisible)
        XCTAssertTrue(editor.jumpToDefinition(symbol: "store.set"))
        XCTAssertTrue(editor.isLibraryBrowserVisible)
        XCTAssertEqual(editor.libraryBrowserSelectedDoc?.qualifiedName, "store.set")
    }

    func testLibraryBrowserSearchFilterAndInsertWithAutoImport() {
        let source = """
        VStack {
            Text("Hello")
        }
        """
        let (editor, window) = makeEditor(source)
        defer { window.close() }

        editor.setLibraryBrowserVisible(true)
        XCTAssertTrue(editor.isLibraryBrowserVisible)
        XCTAssertGreaterThan(editor.libraryBrowserItems.count, 50)

        editor.filterLibraryBrowser(.prelude)
        XCTAssertTrue(editor.libraryBrowserItems.contains("SwitchRow"))

        editor.filterLibraryBrowser(.all)
        editor.searchLibraryBrowser("store.watch")
        XCTAssertTrue(editor.selectLibraryBrowserItem("store.watch"))
        XCTAssertEqual(editor.libraryBrowserSelectedDoc?.qualifiedName, "store.watch")

        let endOfLine = (editor.source as NSString).range(of: "VStack {")
        editor.select(NSRange(location: endOfLine.location, length: 0))
        XCTAssertTrue(editor.insertSelectedLibraryBrowserItem())
        XCTAssertTrue(editor.source.hasPrefix("import store\n"), editor.source)
        XCTAssertTrue(editor.source.contains("store.watch("), editor.source)
    }

    func testEditorWithPopoversAndBrowserDoesNotLeak() {
        weak var weakEditor: LoomEditorView?
        autoreleasepool {
            let (editor, window) = makeEditor("import store\nVStack {\n    Button(\"Save\") { store.set(\"k\", 1) }\n}")
            editor.setLibraryBrowserVisible(true)
            editor.searchLibraryBrowser("store")
            _ = editor.hoverCode(symbol: "store.set")
            let call = (editor.source as NSString).range(of: "store.set(\"k\", ")
            editor.select(NSRange(location: NSMaxRange(call), length: 0))
            editor.showSignatureHelp()
            editor.triggerCompletion()
            weakEditor = editor
            window.contentView = nil
            window.close()
        }
        for _ in 0..<6 {
            autoreleasepool { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        }
        XCTAssertNil(weakEditor, "LoomEditorView leaked after using completion, hover, signature help and library browser")
    }
}
