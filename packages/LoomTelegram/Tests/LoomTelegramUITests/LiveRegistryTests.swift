#if DEBUG
import AppKit
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomTools
@testable import LoomUI
import XCTest

final class LiveRegistryTests: XCTestCase {
    private let id = "main.split"
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("loom-live-\(UUID())")
    private var source: URL { root.appendingPathComponent("packages/ChatListUI/Sources/ChatListUI/Loom/main.split.loom") }
    private var bundled: URL { root.appendingPathComponent("bundled.loom") }
    private var oldCompiler: ((String, String?, LoomLibraries?, LoomTrust) throws -> (document: Document, sourceMap: [Int32: Range<Int>]))!

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: source.deletingLastPathComponent(), withIntermediateDirectories: true)
        try write(layout("leading"))
        try Data(layout("leading").utf8).write(to: bundled)
        oldCompiler = LoomCompilation.compile
        LoomCompilation.compile = { text, prelude, libraries, trust in
            XCTAssertFalse(Thread.isMainThread)
            XCTAssertEqual(trust, .app)
            return try LoomCompiler.compileWithSourceMap(text, prelude: prelude, libraries: libraries, trust: trust)
        }
    }

    override func tearDownWithError() throws {
        LoomCompilation.compile = oldCompiler
        try FileManager.default.removeItem(at: root)
    }

    private func layout(_ side: String) -> String {
        "meta layout = \"\(side)\"\nText(\"Split\")"
    }

    private func write(_ text: String, atomic: Bool = true) throws {
        try Data(text.utf8).write(to: source, options: atomic ? .atomic : [])
    }

    private func waitUntil(_ predicate: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(3)
        while !predicate() && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.005))
        }
        return predicate()
    }

    func testAtomicAndInPlaceEditsAdvanceOnlyTheMatchingDocumentRevision() throws {
        let registry = LoomLiveRegistry(root: root, prelude: "", libraries: .standard)
        registry.register(id: id, bundledSource: bundled)
        XCTAssertTrue(waitUntil { registry.sourceURL(for: id)?.resolvingSymlinksInPath().path == source.resolvingSymlinksInPath().path })
        var revisions: [UInt64] = []
        let observed = registry.revisions.subscribe(id: id) {
            XCTAssertTrue(Thread.isMainThread)
            if let snapshot = registry.revisions.snapshot(for: self.id) { revisions.append(snapshot.revision) }
        }
        let unrelated = registry.revisions.subscribe(id: "ui.menu") { XCTFail("Unrelated document updated") }

        let start = ProcessInfo.processInfo.systemUptime
        try write(layout("trailing"))
        XCTAssertTrue(waitUntil { revisions.count == 1 })
        XCTAssertEqual(registry.revisions.snapshot(for: id)?.document?.meta["layout"]?.asString, "trailing")
        print("Loom checkout save to notification: \((ProcessInfo.processInfo.systemUptime - start) * 1_000) ms")

        try write("invalid !")
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        XCTAssertEqual(revisions.count, 1)
        XCTAssertEqual(registry.revisions.snapshot(for: id)?.document?.meta["layout"]?.asString, "trailing")

        try write(layout("leading"), atomic: false)
        XCTAssertTrue(waitUntil { revisions.count == 2 })
        XCTAssertNil(registry.revisions.snapshot(for: id)?.document)
        XCTAssertEqual(revisions, [1, 2])
        withExtendedLifetime((observed, unrelated)) {}
    }

    func testSidebarEditKeepsTheNavigationStackAndTrailingPane() throws {
        let split = LoomSplit(frame: NSRect(x: 0, y: 0, width: 1_200, height: 500))
        let sidebar = SplitTestPane(width: 300)
        let main = SplitTestPane(width: 900)
        let topics = SplitTestPane(width: 400)
        let rootPage = NSView(frame: main.view.bounds)
        let pushedPage = NSView(frame: main.view.bounds)
        main.view.addSubview(rootPage)
        main.view.addSubview(pushedPage)
        split.setProportion(LoomSplitProportion(min: 650, max: 1_250), state: .dual)
        split.add(pane: sidebar, proportion: LoomSplitProportion(min: 300, max: 300))
        split.add(pane: main, proportion: LoomSplitProportion(min: 380, max: .greatestFiniteMagnitude))
        split.setTrailing(pane: topics, width: 320, minimumLeadingWidth: 380)
        split.layout()
        let oldSidebarX = sidebar.view.frame.minX
        let lifecycle = main.events

        let registry = LoomLiveRegistry(root: root, prelude: "", libraries: .standard)
        registry.register(id: id, bundledSource: bundled)
        let subscription = registry.revisions.subscribe(id: id) {
            split.applySidebarSide(LoomSplitSidebarSide(document: registry.revisions.snapshot(for: self.id)?.document), animated: true)
        }
        try write(layout("trailing"))
        XCTAssertTrue(waitUntil { split.sidebarSide == .trailing })
        XCTAssertGreaterThan(sidebar.view.frame.minX, oldSidebarX)
        XCTAssertTrue(main.view.subviews.last === pushedPage)
        XCTAssertTrue(rootPage.superview === main.view)
        XCTAssertEqual(main.events, lifecycle)
        XCTAssertNotNil(topics.view.superview)
        withExtendedLifetime(subscription) {}
    }

    func testThemeFileInvalidatesAndRestoresThePalette() throws {
        let directory = root.appendingPathComponent("Telegram-Mac")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("LoomTheme.local.json")
        let registry = LoomLiveRegistry(root: root, prelude: "", libraries: .standard, tooling: .telegram)
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.liveAppearance = registry.liveAppearance
        let document = try LoomCompiler.compile("Text(\"Theme\")")
        let view = LoomView(document: document, context: context)
        try Data(##"{"colors":{"accent":"#ff4422"}}"##.utf8).write(to: file, options: .atomic)
        XCTAssertTrue(waitUntil { view.theme.colors["accent"] == LoomTheme.rgb(0xff4422) })
        try FileManager.default.removeItem(at: file)
        XCTAssertTrue(waitUntil { view.theme.colors["accent"] == LoomTheme.light.colors["accent"] })
    }

    func testCheckoutPreludeMatchesBundledPrelude() throws {
        let package = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let resources = package.appendingPathComponent("Sources/LoomTelegram/Resources")
        let source = try String(contentsOf: resources.appendingPathComponent("prelude.loom"), encoding: .utf8)
        XCTAssertTrue(LoomPrelude.expand(LoomPrelude.assemble(source, families: resources.appendingPathComponent("families"))) == LoomPrelude.telegram)
    }
}
#endif
