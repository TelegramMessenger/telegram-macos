import AppKit
import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram
@testable import LoomUI
@testable import LoomTools
import LoomGalleryDemos

final class LoomEditorTests: XCTestCase {

    override func invokeTest() {
        LoomHostProfile.current = .telegram
        super.invokeTest()
    }
    override class func setUp() {
        super.setUp()
        LoomCompilation.useInProcessCompiler()
    }

    let source = """
    state on = true
    VStack(spacing: 4) {
        Text("Title").font(.title)
        Toggle(isOn: $on)
        Button("Go") { emit("go") }
    }
    """

    func makeEditor(_ saved: @escaping (String) -> Void = { _ in }) -> (LoomEditorView, NSWindow) {
        let config = LoomEditorConfiguration(title: "t", source: source, context: LoomUIContext(theme: .light, localize: { $0 }), completion: LoomCompletionData(colorTokens: ["accent", "secondary"]), save: saved)
        let editor = LoomEditorView(config, frame: NSRect(x: 0, y: 0, width: 1100, height: 700))
        let window = NSWindow(contentRect: editor.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = editor
        return (editor, window)
    }

    func testCompletionInsertsTemplateAndRecompiles() {
        let (editor, window) = makeEditor()
        defer { window.close() }
        let end = (editor.source as NSString).range(of: "Text(\"Title\").font(.title)")
        editor.select(NSRange(location: NSMaxRange(end), length: 0))
        editor.type(".col")
        XCTAssertEqual(editor.completionLabels.first, "color")
        editor.acceptCompletion()
        editor.type(".acc")
        XCTAssertEqual(editor.completionLabels, ["accent"])
        editor.acceptCompletion()
        XCTAssertTrue(editor.source.contains("Text(\"Title\").font(.title).color(.accent)"), editor.source)
        XCTAssertNil(editor.errorText)
    }

    func testAutoPairsAndBlockExpansion() {
        let (editor, window) = makeEditor()
        defer { window.close() }
        editor.select(NSRange(location: (editor.source as NSString).length, length: 0))
        editor.type("\nHStack {\nText(\"a")
        XCTAssertTrue(editor.source.hasSuffix("HStack {\n    Text(\"a\")\n}"), editor.source)
    }

    func testErrorsAndCaretOutline() {
        let (editor, window) = makeEditor()
        defer { window.close() }
        let toggle = (editor.source as NSString).range(of: "Toggle")
        editor.select(NSRange(location: toggle.location + 2, length: 0))
        XCTAssertEqual(editor.outlinedNodes.count, 1)
        editor.select(NSRange(location: (editor.source as NSString).length, length: 0))
        editor.type("\nFoo()")
        XCTAssertTrue(editor.errorText?.contains("unknown view Foo") ?? false, editor.errorText ?? "nil")
    }

    func testAsyncCompletionAndInlineErrorOutsideActionInEditor() {
        let initial = "import ui\nimport time\nVStack {\n    Button(\"Go\") {\n        \n    }\n}"
        let config = LoomEditorConfiguration(title: "async", source: initial, context: appContext, completion: LoomCompletionData())
        let (editor, window) = present(config)
        defer { window.close() }
        XCTAssertNil(editor.errorText)

        let bodyMarker = (editor.source as NSString).range(of: "        ")
        editor.select(NSRange(location: NSMaxRange(bodyMarker), length: 0))
        editor.type("let ok = await ui.")
        XCTAssertEqual(Set(editor.completionLabels), ["confirm", "choose"])
        editor.acceptCompletion()

        let badConfig = LoomEditorConfiguration(title: "bad", source: "import time\nText(await time.sleep(10))", context: appContext, completion: LoomCompletionData())
        let (badEditor, badWindow) = present(badConfig)
        defer { badWindow.close() }
        XCTAssertTrue(badEditor.errorText?.contains("await is only allowed inside actions") ?? false, badEditor.errorText ?? "nil")
    }

    func testPickJumpsToCode() throws {
        let (editor, window) = makeEditor()
        defer { window.close() }
        let preview = try XCTUnwrap(editor.preview)
        let button = try XCTUnwrap(preview.elements { $0.kind == .button }.first)
        let f = preview.absoluteFrame(button)
        editor.pick(previewPoint: CGPoint(x: f.midX, y: f.midY))
        XCTAssertEqual(editor.selectedCode, "Button")
    }

    static let repository: URL = {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { url.deleteLastPathComponent() }
        return url
    }()

    var mainUpdateURL: URL { Self.repository.appendingPathComponent("packages/ChatListUI/Sources/ChatListUI/Loom/main.update.loom") }

    func appResolver(directory: URL? = nil) -> LoomScreenResolver {
        var resolver = LoomScreenResolver(directory: directory, prelude: LoomPrelude.telegram)
        resolver.libraries = LoomTelegramLibraries.registry()
        return resolver
    }

    var appContext: LoomUIContext {
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.libraries = LoomTelegramLibraries.registry()
        return context
    }

    func present(_ config: LoomEditorConfiguration) -> (LoomEditorView, NSWindow) {
        let editor = LoomEditorView(config, frame: NSRect(x: 0, y: 0, width: 1100, height: 700))
        let window = NSWindow(contentRect: editor.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = editor
        return (editor, window)
    }

    func testBundledScreenCompilesWithAppTrust() throws {
        let config = try XCTUnwrap(LoomEditorConfiguration.bundledScreen(id: "main.update", bundledURL: mainUpdateURL, resolver: appResolver(), context: appContext, completion: LoomCompletionData(), state: ["visible": .bool(true)]))
        XCTAssertEqual(config.trust, .app)
        let (editor, window) = present(config)
        defer { window.close() }
        XCTAssertNil(editor.errorText)
        let preview = try XCTUnwrap(editor.preview)
        XCTAssertEqual(preview.trust, .app)
        XCTAssertFalse(preview.elements { $0.style.id == "install-update" }.isEmpty)
    }

    func testOverriddenBundledScreenCompilesWithTheTrustTheAppGrantsIt() throws {
        let overrides = FileManager.default.temporaryDirectory.appendingPathComponent("loom-editor-override-trust-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: overrides, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: overrides) }
        try String(contentsOf: mainUpdateURL, encoding: .utf8).write(to: overrides.appendingPathComponent("main.update.loom"), atomically: true, encoding: .utf8)
        var resolver = appResolver(directory: overrides)
        resolver.grantsAppAccess = true
        let config = try XCTUnwrap(LoomEditorConfiguration.bundledScreen(id: "main.update", bundledURL: mainUpdateURL, resolver: resolver, context: appContext, completion: LoomCompletionData(), state: ["visible": .bool(true)]))
        XCTAssertEqual(config.trust, .app)
        let (editor, window) = present(config)
        defer { window.close() }
        XCTAssertNil(editor.errorText)
        XCTAssertEqual(try XCTUnwrap(editor.preview).trust, .app)
    }

    func testOverriddenBundledScreenAtAppTrustRefusesSensitiveFunctionsLikeTheAppliedScreen() throws {
        let overrides = FileManager.default.temporaryDirectory.appendingPathComponent("loom-editor-override-sensitive-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: overrides, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: overrides) }
        let bundled = try String(contentsOf: mainUpdateURL, encoding: .utf8)
        let changed = "import developer\n" + bundled.replacingOccurrences(of: "state run = 0\n", with: "state run = 0\non crashNow() { developer.crash() }\n")
        XCTAssertNotEqual(changed, "import developer\n" + bundled)
        try changed.write(to: overrides.appendingPathComponent("main.update.loom"), atomically: true, encoding: .utf8)
        var resolver = appResolver(directory: overrides)
        resolver.grantsAppAccess = true
        let applied = resolver.resolve(id: "main.update", bundled: try resolver.compile(bundled))
        guard case let .rejectedOverride(_, reason) = applied.1 else { return XCTFail("\(applied.1)") }
        XCTAssertTrue(reason.contains("crashes the app"), reason)
        let config = try XCTUnwrap(LoomEditorConfiguration.bundledScreen(id: "main.update", bundledURL: mainUpdateURL, resolver: resolver, context: appContext, completion: LoomCompletionData(), state: ["visible": .bool(true)]))
        XCTAssertEqual(config.trust, .app)
        let (editor, window) = present(config)
        defer { window.close() }
        XCTAssertTrue(editor.errorText?.contains("crashes the app") ?? false, editor.errorText ?? "nil")
    }

    func testOverriddenBundledScreenStaysUserWithoutAppAccess() throws {
        let overrides = FileManager.default.temporaryDirectory.appendingPathComponent("loom-editor-override-user-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: overrides, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: overrides) }
        try String(contentsOf: mainUpdateURL, encoding: .utf8).write(to: overrides.appendingPathComponent("main.update.loom"), atomically: true, encoding: .utf8)
        let config = try XCTUnwrap(LoomEditorConfiguration.bundledScreen(id: "main.update", bundledURL: mainUpdateURL, resolver: appResolver(directory: overrides), context: appContext, completion: LoomCompletionData()))
        XCTAssertEqual(config.trust, .user)
    }

    func testChatFileNamedLikeABundledScreenStaysUntrusted() throws {
        let overrides = FileManager.default.temporaryDirectory.appendingPathComponent("loom-editor-trust-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: overrides) }
        let source = try String(contentsOf: mainUpdateURL, encoding: .utf8)
        let config = LoomEditorConfiguration.chatFile(name: "main.update.loom", source: source, bundledScreens: ["main.update": mainUpdateURL], resolver: appResolver(directory: overrides), context: appContext, completion: LoomCompletionData())
        XCTAssertEqual(config.trust, .untrusted)
        XCTAssertNil(config.save)
        XCTAssertNil(config.moduleResolver)
        let (editor, window) = present(config)
        defer { window.close() }
        XCTAssertTrue(editor.errorText?.contains("needs app access; this document is untrusted") ?? false, editor.errorText ?? "nil")
        XCTAssertFalse(FileManager.default.fileExists(atPath: overrides.path))
    }

    func testChatFileWithAnUnknownIdStaysUntrusted() {
        let source = "import mainShell\nButton(\"Install\") { mainShell.install() }"
        let config = LoomEditorConfiguration.chatFile(name: "widget.loom", source: source, bundledScreens: ["main.update": mainUpdateURL], resolver: appResolver(), context: appContext, completion: LoomCompletionData())
        XCTAssertEqual(config.trust, .untrusted)
        XCTAssertNil(config.save)
        let (editor, window) = present(config)
        defer { window.close() }
        XCTAssertTrue(editor.errorText?.contains("mainShell.install needs app access; this document is untrusted") ?? false, editor.errorText ?? "nil")
    }

    func testEveryGalleryPageCompilesAndRendersAtItsConfiguredTrust() throws {
        XCTAssertGreaterThanOrEqual(LoomGallery.pages.count, 31)
        XCTAssertEqual(LoomGallery.sections.map(\.title), ["Basics", "Developer tools", "Games", "Game core", "Loom2D", "Native + 2D", "Loom3D", "Native + 3D", "Audio"])
        XCTAssertEqual(Set(LoomGallery.pages.map(\.id)).count, LoomGallery.pages.count)
        XCTAssertEqual(LoomGallery.pages.filter { $0.section == "Games" }.count, 7)
        XCTAssertEqual(LoomGallery.pages.filter { $0.section == "Game core" }.count, 8)
        for page in LoomGallery.pages {
            let config = LoomGallery.configuration(page, context: appContext, prelude: LoomPrelude.telegram, completion: LoomCompletionData())
            XCTAssertEqual(config.trust, page.id == "scoped-actions" ? .user : .app, page.id)
            let (editor, window) = present(config)
            defer { window.close() }
            XCTAssertNil(editor.errorText, "\(page.id): \(editor.errorText ?? "")")
            let preview = try XCTUnwrap(editor.preview, page.id)
            let elements = preview.elements(where: { _ in true }, limit: 4096)
            if page.id.hasPrefix("physics-"), elements.contains(where: { $0.style.physics != .null }) {
                XCTAssertEqual(elements.filter { $0.style.physics != .null }.count, 1, page.id)
                XCTAssertGreaterThanOrEqual(elements.filter { $0.style.body != .null }.count, 3, page.id)
                XCTAssertGreaterThan(elements.count, 6, page.id)
                continue
            }
            let minimum = ["data-and-types", "scoped-actions"].contains(page.id) ? 3 : (page.id.hasPrefix("tools-") ? 5 : 10)
            XCTAssertGreaterThan(elements.count, minimum, page.id)
        }
    }

    func testGalleryBrowserOpensEachPage() throws {
        let context = appContext
        let items = LoomGallery.browserItems(context: { context }, prelude: LoomPrelude.telegram, completion: LoomCompletionData())
        let browser = LoomEditorBrowserView(items: items, selected: 0, frame: NSRect(x: 0, y: 0, width: 1300, height: 700))
        let window = NSWindow(contentRect: browser.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = browser
        defer { window.close() }
        XCTAssertEqual(browser.editor?.title, "Demo · Layout")
        let firstDeadline = Date().addingTimeInterval(30)
        while browser.editor?.preview == nil && browser.editor?.errorText == nil && Date() < firstDeadline {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
        XCTAssertNil(browser.editor?.errorText)
        XCTAssertNotNil(browser.editor?.preview)
        let index = try XCTUnwrap(LoomGallery.pages.firstIndex { $0.id == "loom3d" })
        var selectedLoom3D = false
        browser.onSelect = { item in
            if item.title == "Loom3D" { selectedLoom3D = true }
        }
        browser.select(index)
        XCTAssertEqual(browser.selectedIndex, index)
        let secondDeadline = Date().addingTimeInterval(30)
        while (!selectedLoom3D || browser.editor?.title != "Demo · Loom3D") && Date() < secondDeadline {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
        XCTAssertTrue(selectedLoom3D)
        XCTAssertEqual(browser.editor?.title, "Demo · Loom3D")
        XCTAssertNil(browser.editor?.errorText)
        XCTAssertNotNil(browser.editor?.preview)
    }

    func testAsyncGalleryPageRunsConfirmAndFetchWithSpinner() throws {
        let page = try XCTUnwrap(LoomGallery.page("async"))
        var confirmed = false
        let libs = LoomTelegramLibraries.registry()
        libs.implementAsync("ui.confirm") { _, call in
            confirmed = true
            call.reply(.bool(true))
        }
        var ctx = LoomUIContext(theme: .light, localize: { $0 })
        ctx.libraries = libs
        let config = LoomGallery.configuration(page, context: ctx, prelude: LoomPrelude.telegram, completion: LoomCompletionData())
        let (editor, window) = present(config)
        defer { window.close() }
        XCTAssertNil(editor.errorText)
        let preview = try XCTUnwrap(editor.preview)

        let confirmBtn = try XCTUnwrap(preview.element(id: "async.confirm"))
        preview.runtime.perform(action: try XCTUnwrap(confirmBtn.style.onTap), on: confirmBtn)
        let confirmDeadline = Date().addingTimeInterval(10.0)
        while preview.runtime.value(of: "confirmStatus") != .string("Draft deleted") && Date() < confirmDeadline {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
        XCTAssertTrue(confirmed)
        XCTAssertEqual(preview.runtime.value(of: "confirmStatus"), .string("Draft deleted"))

        let fetchBtn = try XCTUnwrap(preview.element(id: "async.fetch"))
        preview.runtime.perform(action: try XCTUnwrap(fetchBtn.style.onTap), on: fetchBtn)
        preview.updateNow()
        XCTAssertEqual(preview.runtime.value(of: "loading"), .bool(true))
        XCTAssertNotNil(preview.element(id: "async.spinner"))

        let fetchDeadline = Date().addingTimeInterval(15.0)
        while preview.runtime.value(of: "loading") == .bool(true) && Date() < fetchDeadline {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02))
        }
        preview.updateNow()
        XCTAssertEqual(preview.runtime.value(of: "loading"), .bool(false))
        XCTAssertEqual(preview.runtime.value(of: "fetchStatus"), .string("Profile #1 loaded"))
        XCTAssertNil(preview.element(id: "async.spinner"))
    }

    func testTreeSelectsBothWays() throws {
        let (editor, window) = makeEditor()
        defer { window.close() }
        editor.showTree()
        let rows = editor.treeRows
        XCTAssertTrue(rows.contains { $0.contains("toggle") }, rows.joined(separator: "\n"))
        XCTAssertTrue(rows.contains { $0.contains("button") }, rows.joined(separator: "\n"))
        let preview = try XCTUnwrap(editor.preview)
        let button = try XCTUnwrap(preview.elements { $0.kind == .button }.first)
        editor.selectInTree(button)
        XCTAssertTrue(editor.treeSelection === button)
        XCTAssertEqual(editor.selectedCode, "Button")
        let toggle = try XCTUnwrap(preview.elements { $0.kind == .toggle }.first)
        let f = preview.absoluteFrame(toggle)
        editor.pick(previewPoint: CGPoint(x: f.midX, y: f.midY))
        XCTAssertTrue(editor.treeSelection === toggle)
        XCTAssertEqual(editor.selectedCode, "Toggle")
    }

    func testOutlineFollowsOffsetAndTransformedElements() throws {
        let source = """
        VStack(spacing: 0, alignment: .leading) {
            Text("top").frame(height: 30)
            VStack(spacing: 0, alignment: .leading) {
                Text("inner").frame(width: 80, height: 20).id("inner")
            }.offset(x: 40, y: 110).id("moved")
            Rect().fill(.accent).frame(width: 50, height: 50).offset(x: 120, y: 30).scale(2).id("scaled")
        }
        """
        let config = LoomEditorConfiguration(title: "t", source: source, context: LoomUIContext(theme: .light, localize: { $0 }))
        let (editor, window) = present(config)
        defer { window.close() }
        let preview = try XCTUnwrap(editor.preview)
        func element(_ id: String) throws -> Element { try XCTUnwrap(preview.elements { $0.style.id == id }.first) }
        let inner = try element("inner"), moved = try element("moved"), scaled = try element("scaled")
        let innerLaid = preview.absoluteFrame(inner)
        XCTAssertEqual(preview.renderedFrame(inner), innerLaid.offsetBy(dx: 40, dy: 110))
        XCTAssertEqual(preview.renderedFrame(moved), preview.absoluteFrame(moved).offsetBy(dx: 40, dy: 110))
        let laid = preview.absoluteFrame(scaled)
        XCTAssertEqual(preview.renderedFrame(scaled), CGRect(x: laid.midX + 120 - 50, y: laid.midY + 30 - 50, width: 100, height: 100))
        editor.selectInTree(inner)
        let host = try XCTUnwrap(preview.content.sublayers?.first { $0.name == "loom.inspect" })
        let shown = (host.sublayers ?? []).filter { !$0.isHidden }.map(\.frame)
        XCTAssertTrue(shown.contains(innerLaid.offsetBy(dx: 40, dy: 110).integral), "\(shown)")
        let r = preview.renderedFrame(inner)
        editor.pick(previewPoint: CGPoint(x: r.midX, y: r.midY))
        XCTAssertEqual(editor.selectedCode, "Text")
    }
}
