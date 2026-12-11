import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class AIShortcutLibraryFlowTests: XCTestCase {
    private final class Calls {
        var actions: [String] = []
        var menu: [LoomMenuItem] = []
        var confirmation: [Value] = []
        var update: ((Value) -> Void)?
    }

    private let digest = AIShortcutLibraryFlowTests.item("digest", title: "Digest")
    private let reply = AIShortcutLibraryFlowTests.item("reply", title: "Reply", needsChat: true)
    private let starter = AIShortcutLibraryFlowTests.item("starter", title: "Starter")

    private static func item(_ id: String, title: String, needsChat: Bool = false) -> Value {
        .record([
            "id": .string(id), "title": .string(title), "icon": .string(""),
            "steps": .list([.string(needsChat ? "send" : "say")]), "needsChat": .bool(needsChat),
        ])
    }

    private func library(_ saved: [Value], starters: [Value], pinned: [String], hasContents: Bool, hasChat: Bool) -> Value {
        .record([
            "saved": .list(saved), "starters": .list(starters),
            "pinned": .record(Dictionary(uniqueKeysWithValues: pinned.map { ($0, .bool(true)) })),
            "hasContents": .bool(hasContents), "hasChat": .bool(hasChat),
        ])
    }

    private func screen(_ calls: Calls, hasContents: Bool = true, hasChat: Bool = true) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("AIAssistantUI/Sources/AIAssistantUI/Loom/ai.shortcut.library.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        let initial = library([digest, reply], starters: [starter], pinned: ["digest"], hasContents: hasContents, hasChat: hasChat)
        libraries.implementSource("shortcutLibrary.items") { _, _, update in
            calls.update = update
            update(initial)
            return { calls.update = nil }
        }
        for action in ["edit", "run", "setPinned", "duplicate", "delete", "move"] {
            libraries.implementAction("shortcutLibrary." + action) { args, _ in
                calls.actions.append(([action] + args.map { $0 == .null ? "nil" : $0.text }).joined(separator: "|"))
            }
        }
        libraries.implementAction("ui.menu") { args, _ in
            XCTAssertEqual(args[0], .string("shortcutPicked"))
            calls.menu = LoomMenuItem.parse(args[1])
        }
        libraries.implementAction("ui.confirm") { args, _ in calls.confirmation = args }
        libraries.implementAction("ui.done") { args, _ in
            XCTAssertTrue(args.isEmpty)
            calls.actions.append("done")
        }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.meta["presentation"], .string("modal"))
        XCTAssertEqual(document.meta["closeButton"], .bool(true))
        XCTAssertEqual(document.meta["width"], .int(380))
        let localize = DefaultEnvironment(strings: [
            "AIShortcut.LibraryController.CopySuffix": " copy",
            "AIAssistant.Shortcuts.DeleteShortcut": "Delete %1$@?",
        ])
        let runtime = LoomRuntime(document: document, environment: localize, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func elements(_ runtime: LoomRuntime, matching: (Element) -> Bool) -> [Element] {
        _ = runtime.flush()
        runtime.realizeFixtureRows()
        var result: [Element] = []
        func visit(_ element: Element) {
            if matching(element) { result.append(element) }
            element.children.forEach(visit)
        }
        visit(runtime.root)
        return result
    }

    private func tap(_ runtime: LoomRuntime, _ id: String, menu: Bool = false) throws {
        let element = try XCTUnwrap(elements(runtime, matching: { $0.style.id == id }).first, id)
        runtime.perform(action: try XCTUnwrap(menu ? element.style.onMenu : element.style.onTap), on: element)
        _ = runtime.flush()
    }

    private func pick(_ action: String, _ id: String, _ calls: Calls, _ runtime: LoomRuntime) throws {
        let reply: Value = .list([.string(action), .string(id)])
        let item = try XCTUnwrap(calls.menu.first { $0.reply == reply })
        XCTAssertTrue(runtime.handle("shortcutPicked", [item.reply]))
        _ = runtime.flush()
    }

    func testRunRequiresAssistantContentsAndALinkedChatWhenTheScriptNeedsOne() throws {
        let calls = Calls()
        let runtime = try screen(calls, hasChat: false)
        try tap(runtime, "shortcut.reply")
        XCTAssertEqual(calls.menu.map(\.icon), ["menu_add", "menu_edit", "menu_copy", nil, "menu_delete"])
        try tap(runtime, "shortcut.digest", menu: true)
        XCTAssertEqual(calls.menu.map(\.icon), ["menu_play", "menu_clear_history", "menu_edit", "menu_copy", nil, "menu_delete"])
        try pick("run", "digest", calls, runtime)
        XCTAssertEqual(calls.actions, ["done", "run|digest"])

        let offlineCalls = Calls()
        let offline = try screen(offlineCalls, hasContents: false, hasChat: false)
        try tap(offline, "shortcut.digest")
        XCTAssertFalse(offlineCalls.menu.contains { $0.icon == "menu_play" })
        XCTAssertTrue(offlineCalls.actions.isEmpty)

        let linkedCalls = Calls()
        let linked = try screen(linkedCalls)
        try tap(linked, "shortcut.reply")
        try pick("run", "reply", linkedCalls, linked)
        XCTAssertEqual(linkedCalls.actions, ["done", "run|reply"])
    }

    func testCreateEditDuplicateAndGlobalPinUpdateTheVisibleRows() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        try tap(runtime, "new")
        try tap(runtime, "shortcut.starter")
        XCTAssertEqual(calls.menu.map(\.icon), ["menu_play", "menu_add", "menu_edit", "menu_copy"])
        try pick("edit", "starter", calls, runtime)
        try pick("duplicate", "starter", calls, runtime)
        try pick("pin", "starter", calls, runtime)
        let pinned = Self.item("saved-starter", title: "Starter")
        let updated = library([digest, reply, pinned], starters: [], pinned: ["digest", "saved-starter"], hasContents: true, hasChat: true)
        calls.update?(updated)
        _ = runtime.flush()
        XCTAssertTrue(elements(runtime, matching: { $0.style.id == "shortcut.starter" }).isEmpty)
        try tap(runtime, "shortcut.saved-starter")
        try pick("unpin", "saved-starter", calls, runtime)
        XCTAssertEqual(calls.actions, ["edit|nil|new", "edit|starter|shortcut.starter", "duplicate|starter|Starter copy", "setPinned|starter|true", "setPinned|saved-starter|false"])
        XCTAssertEqual(runtime.value(of: "library"), updated)
        XCTAssertEqual(elements(runtime, matching: { $0.style.image == "icon.shortcutLibraryPinned" }).count, 2)
        calls.update?(library([digest, reply, pinned], starters: [], pinned: ["digest"], hasContents: true, hasChat: true))
        XCTAssertEqual(elements(runtime, matching: { $0.style.image == "icon.shortcutLibraryPinned" }).count, 1)
    }

    func testDeleteAsksFirstAndUsesThePinnedShortcutWarning() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        try tap(runtime, "shortcut.reply")
        try pick("delete", "reply", calls, runtime)
        XCTAssertEqual(calls.confirmation[2], .string("AIShortcut.ChipMenu.RemovedFromLibrary"))
        XCTAssertTrue(calls.actions.isEmpty)
        try tap(runtime, "shortcut.digest")
        XCTAssertTrue(try XCTUnwrap(calls.menu.last).destructive)
        XCTAssertTrue(calls.menu[calls.menu.count - 2].separator)
        try pick("delete", "digest", calls, runtime)
        XCTAssertEqual(calls.confirmation.map(\.text), ["deleteConfirmed", "Delete Digest?", "AIShortcut.ChipMenu.RemovedFromAllChats", "AIAssistant.Shortcuts.Delete"])
        XCTAssertTrue(runtime.handle("deleteConfirmed"))
        XCTAssertTrue(runtime.handle("deleteConfirmed"))
        let updated = library([reply], starters: [starter], pinned: [], hasContents: true, hasChat: true)
        calls.update?(updated)
        _ = runtime.flush()
        XCTAssertEqual(calls.actions, ["delete|digest"])
        XCTAssertEqual(runtime.value(of: "deleting"), .null)
        XCTAssertEqual(runtime.value(of: "library"), updated)
        XCTAssertTrue(elements(runtime, matching: { $0.style.id == "shortcut.digest" }).isEmpty)
    }

    func testOnlySavedShortcutsReorderAndTheListFollowsTheStore() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        let loops = elements(runtime, matching: { $0.style.onMove != nil })
        XCTAssertEqual(loops.count, 1)
        let loop = try XCTUnwrap(loops.first)
        runtime.performMove(loop, from: 0, to: 0)
        runtime.performMove(loop, from: 0, to: 1)
        XCTAssertEqual(calls.actions, ["move|digest|1"])
        let updated = library([reply, digest], starters: [starter], pinned: ["digest"], hasContents: true, hasChat: true)
        calls.update?(updated)
        XCTAssertEqual(elements(runtime, matching: { $0.style.id.hasPrefix("shortcut.") }).map(\.style.id), ["shortcut.reply", "shortcut.digest", "shortcut.starter"])
        XCTAssertEqual(runtime.value(of: "library"), updated)
    }
}
