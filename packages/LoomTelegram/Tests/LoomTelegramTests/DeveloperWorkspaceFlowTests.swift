// Loom Developer workspace (developer.workspace), each asserted below:
// 1. Without a project the welcome view offers Create New Project… (the template sheet, Create starts the picked template with the typed name) and Open Existing…, and lists the recent projects with their menus (welcome).
// 2. A project's menu runs open, duplicate, reveal, export, install and delete after a confirmation, on that project (welcome).
// 3. The tool bar has the navigator toggle, Run, Stop, the scheme selector, the status capsule, New, the templates and the debug and inspector toggles; Run, Stop and the toggles act, and ⌘R, ⌘., ⌘0, ⇧⌘Y, ⌥⌘0, ⌘N and ⌘S reach the same actions (toolbar).
// 4. The status capsule reads Running, Failed with the error count, or Ready, and clicking it opens the issue navigator (status).
// 5. The navigator switches between the project tree (a file row opens the file), the issues grouped by file (an issue reveals its location) and all projects (navigator).
// 6. The scheme menu picks the access level and switches single permissions; the debug area's scopes show the log, the errors and the access switches (scheme and debug area).
// 7. plugin.json opens as a structured manifest editor with a JSON toggle; editing a General field writes it (manifest).
// 8. At App access the notice and the "App · this Mac only" badges show, and the project menu disables Export (app access).
// 9. An assistant run from outside opens the project when another one is open and runs it (external run).
// 10. Deleting a project or a file needs no confirmation; the file menu renames, duplicates and deletes; the toast's Undo and the history actions undo (undo).
// 11. Unsaved edits show a dot in the jump bar and on the file in the navigator; ⌘S saves, the capsule flashes "Saved main.loom" and the dots clear; a failed save flashes the reason (save indicator).
// 12. The Telegram Screens navigator lists the bundled screens by package (a filter lists matches flat) and opens one; a screen project shows Applied, Bundled or "Modified, not applied" in the status capsule, its scheme menu offers Revert to Last Applied and Revert to Bundled, and the welcome view opens the section (screens).
// 13. The Loom Demos navigator offers the download, lists the demo pages by section and opens one read-only; a demo project offers Duplicate as Project in the jump bar and the scheme menu (demos).
// 14. The Library navigator (⇧⌘L or its navigator button) searches with filter chips, shows the selected entry's signature and example, and inserts an entry on double-click or Insert (library).
// 15. A screen or demo shows the live preview beside the editor (the eye in the jump bar and ⌥⌘↩ hide it), and the debug area gains State (a value edits the slot), Events (Clear empties them) and Tree (preview).
import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class DeveloperWorkspaceFlowTests: XCTestCase {
    private final class Calls {
        var actions: [String] = []
        var menus: [String] = []
        var menuItems: [Value] = []
        var confirms: [String] = []
    }

    private let strings = [
        "LoomDeveloper.StatusRunning": "Running %@",
        "LoomDeveloper.StatusFailedErrors": "Failed — %@ errors",
        "LoomDeveloper.StatusReady": "%@ · Ready",
        "LoomDeveloper.StatusErrors": "%@ errors",
        "LoomDeveloper.StatusNotApplied": "%@ · Modified, not applied",
        "LoomDeveloper.StatusApplied": "%@ · Applied",
        "LoomDeveloper.StatusBundled": "%@ · Bundled",
        "LoomDeveloper.StateRunning": "Running",
        "LoomDeveloper.StateReady": "Ready",
        "LoomDeveloper.StateDemo": "Read-only demo",
        "LoomDeveloper.StateNotApplied": "Not applied",
        "LoomDeveloper.StateApplied": "Applied",
        "LoomDeveloper.StateBundled": "Bundled",
    ]

    private func project(_ key: String = "/p/unread", access: String = "full", phase: String = "running", file: String = "documents/main.loom", dirty: Bool = false) -> Value {
        let paths = ["plugin.json", "documents/main.loom"]
        var tree: [Value] = [.record(["kind": .string("file"), "id": .string("file:plugin.json"), "path": .string("plugin.json"), "name": .string("plugin.json"), "depth": .int(1), "icon": .string("gearshape.fill"), "current": .bool(file == "plugin.json")])]
        tree.append(.record(["kind": .string("group"), "id": .string("group:documents"), "path": .string("documents"), "name": .string("documents"), "depth": .int(1), "icon": .string("folder.fill"), "current": .bool(false)]))
        tree.append(.record(["kind": .string("file"), "id": .string("file:documents/main.loom"), "path": .string("documents/main.loom"), "name": .string("main.loom"), "depth": .int(2), "icon": .string("doc"), "current": .bool(file == "documents/main.loom"), "dirty": .bool(dirty && file == "documents/main.loom")]))
        return .record([
            "key": .string(key), "name": .string("Unread"), "pluginID": .string("dev.unread"), "folder": .string(key), "linked": .bool(false),
            "files": .list(paths.map { .record(["path": .string($0), "current": .bool($0 == file)]) }), "tree": .list(tree),
            "file": .string(file), "dirty": .bool(dirty), "installed": .bool(true), "enabled": .bool(true), "phase": .string(phase),
            "access": .string(access), "appAvailable": .bool(true),
            "grants": .list([.record(["id": .string("chats.read"), "required": .bool(true), "reason": .string("Show chats"), "allowed": .bool(true), "granted": .bool(true)])]),
            "manifestName": .string("Unread"), "manifestID": .string("dev.unread"), "version": .string("1.0.0"), "author": .string("Me"),
            "entries": .list([]), "points": .list([]), "catalog": .list([]), "recordNotice": .string(""),
        ])
    }

    private static let screenItems: [Value] = [
        .record(["id": .string("chat.list"), "key": .string("screen:chat.list"), "group": .string("ChatListUI"), "note": .string(""), "overridden": .bool(true), "locked": .bool(false)]),
        .record(["id": .string("settings.root"), "key": .string("screen:settings.root"), "group": .string("SettingsUI"), "note": .string(""), "overridden": .bool(false), "locked": .bool(false)]),
        .record(["id": .string("auth.phone"), "key": .string("screen:auth.phone"), "group": .string("AuthUI"), "note": .string(""), "overridden": .bool(false), "locked": .bool(true)]),
    ]

    private func screenProject(draft: Bool, overridden: Bool, phase: String = "stopped") -> Value {
        .record([
            "key": .string("screen:chat.list"), "kind": .string("screen"), "kindTitle": .string("Telegram screen"), "name": .string("chat.list"),
            "pluginID": .string("ChatListUI"), "folder": .string(""), "linked": .bool(false),
            "files": .list([.record(["path": .string("chat.list.loom"), "current": .bool(true)])]),
            "tree": .list([.record(["kind": .string("file"), "id": .string("file:chat.list.loom"), "path": .string("chat.list.loom"), "name": .string("chat.list.loom"), "depth": .int(1), "icon": .string("doc"), "current": .bool(true)])]),
            "file": .string("chat.list.loom"), "dirty": .bool(false), "installed": .bool(overridden), "enabled": .bool(overridden),
            "overridden": .bool(overridden), "draft": .bool(draft), "canRevert": .bool(overridden || draft), "readOnly": .bool(false),
            "phase": .string(phase), "access": .string("full"), "appAvailable": .bool(false), "grants": .list([]),
            "manifestName": .string(""), "manifestID": .string(""), "version": .string(""), "author": .string(""),
            "entries": .list([]), "points": .list([]), "catalog": .list([]), "recordNotice": .string(""),
        ])
    }

    private func demoProject() -> Value {
        .record([
            "key": .string("demo:layout"), "kind": .string("demo"), "kindTitle": .string("Demo · read-only"), "name": .string("Stacks"),
            "pluginID": .string("Layout"), "folder": .string(""), "linked": .bool(false),
            "files": .list([.record(["path": .string("layout.loom"), "current": .bool(true)])]),
            "tree": .list([.record(["kind": .string("file"), "id": .string("file:layout.loom"), "path": .string("layout.loom"), "name": .string("layout.loom"), "depth": .int(1), "icon": .string("doc"), "current": .bool(true)])]),
            "file": .string("layout.loom"), "dirty": .bool(false), "installed": .bool(false), "enabled": .bool(false), "readOnly": .bool(true),
            "phase": .string("stopped"), "access": .string("full"), "appAvailable": .bool(false), "grants": .list([]),
            "manifestName": .string(""), "manifestID": .string(""), "version": .string(""), "author": .string(""),
            "entries": .list([]), "points": .list([]), "catalog": .list([]), "recordNotice": .string(""),
        ])
    }

    private static let livePreview: Value = .record([
        "available": .bool(true), "error": .string(""), "blocked": .string(""),
        "state": .list([.record(["name": .string("count"), "value": .string("0")])]),
        "events": .list([.record(["index": .int(0), "time": .string("12:00:00.000"), "name": .string("tapped"), "args": .string("1")])]),
        "tree": .list([.record(["index": .int(0), "depth": .int(0), "kind": .string("vstack"), "id": .string(""), "frame": .string("0, 0  320×200"), "layers": .int(3), "flags": .string("")]),
                       .record(["index": .int(1), "depth": .int(1), "kind": .string("text"), "id": .string("title"), "frame": .string("0, 0  320×20"), "layers": .int(1), "flags": .string("")])]),
    ])

    private func screen(project: Value, errors: Int = 1, toast: Value = .record([:]), flash: Value = .record([:]), demosPhase: String = "ready", preview: Value = .record(["available": .bool(false)]), bridge: Value = .record([:]), calls: Calls) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("SettingsUI/Sources/SettingsUI/Loom/developer.workspace.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        let diagnostics: [Value] = (0..<errors).map { index in
            .record(["index": .int(index), "file": .string("documents/main.loom"), "line": .int(3), "column": .int(1), "message": .string("bad"), "location": .string("documents/main.loom:3:1")])
        }
        let issues: [Value] = errors == 0 ? [] : [.record(["file": .string("documents/main.loom"), "name": .string("main.loom"), "icon": .string("doc"), "count": .int(errors),
                                                          "items": .list((0..<errors).map { .record(["index": .int($0), "line": .int(3), "column": .int(1), "message": .string("bad")]) })])]
        libraries.implementSource("loomdev.state") { _, _, update in
            update(.record([
                "templates": .list([.record(["kind": .string("empty"), "title": .string("Empty add-on"), "summary": .string("")]),
                                    .record(["kind": .string("panel"), "title": .string("Panel"), "summary": .string("")])]),
                "projects": .list([.record(["key": .string("/p/unread"), "name": .string("Unread"), "pluginID": .string("dev.unread"), "linked": .bool(false), "installed": .bool(true), "running": .bool(false), "access": .string("full")]),
                                   .record(["key": .string("/p/clock"), "name": .string("Clock"), "pluginID": .string("dev.clock"), "linked": .bool(true), "installed": .bool(false), "running": .bool(false), "access": .string("full")])]),
                "project": project,
                "diagnostics": .list(diagnostics), "issues": .list(issues),
                "log": .list([.record(["time": .string("12:00:00"), "text": .string("Installed"), "error": .bool(false)])]), "journal": .list([]), "notice": .string(""), "runError": .string(""),
                "toast": toast, "flash": flash,
                "screensAvailable": .bool(true), "screens": .list(Self.screenItems),
                "preview": preview, "bridge": bridge,
                "demos": .record(["phase": .string(demosPhase), "stale": .bool(false), "source": .string("github.com/TelegramMessenger/Loom-demo"), "done": .int(0), "total": .int(0),
                                  "sections": .list(demosPhase == "ready" ? [.record(["section": .string("Layout"), "items": .list([.record(["id": .string("layout"), "key": .string("demo:layout"), "title": .string("Stacks"), "summary": .string("VStack and HStack")])])])] : [])]),
                "library": .record(["filter": .string("all"),
                                    "items": .list([.record(["id": .string("VStack"), "name": .string("VStack"), "kind": .string("view"), "category": .string("Views"), "summary": .string("A vertical stack"), "selected": .bool(true)]),
                                                    .record(["id": .string(".padding"), "name": .string("padding"), "kind": .string("modifier"), "category": .string("Modifiers"), "summary": .string("Insets"), "selected": .bool(false)])]),
                                    "selected": .record(["id": .string("VStack"), "name": .string("VStack"), "signature": .string("VStack(spacing:) { … }"), "summary": .string("A vertical stack"), "example": .string("VStack { Text(\"a\") }"), "trust": .string("")])]),
                "screenGroups": .list(["AuthUI", "ChatListUI", "SettingsUI"].map { group in
                    let items = Self.screenItems.filter { if case let .record(r) = $0 { return r["group"] == .string(group) }; return false }
                    var current = false
                    if case let .record(p) = project, case let .string(key)? = p["key"] { current = items.contains { if case let .record(r) = $0 { return r["key"] == .string(key) }; return false } }
                    return .record(["group": .string(group), "count": .int(items.count), "current": .bool(current), "items": .list(items)])
                }),
            ]))
            return {}
        }
        for qualified in LoomTelegramLibraries.loomdev.functions.map(\.name) {
            let name = qualified.hasPrefix("loomdev.") ? String(qualified.dropFirst("loomdev.".count)) : qualified
            guard name != "state" else { continue }
            libraries.implementAction("loomdev." + name) { args, _ in
                calls.actions.append(([name] + args.map { argument -> String in if case let .bool(flag) = argument { return flag ? "true" : "false" }; return argument.asString ?? argument.asInt.map { String($0) } ?? "" }).joined(separator: " "))
            }
        }
        libraries.implementAction("ui.menu") { args, _ in
            calls.menus.append(args[0].text)
            calls.menuItems = args[1].asList ?? []
        }
        libraries.implementAction("ui.confirm") { args, _ in calls.confirms.append(args[0].text) }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let runtime = LoomRuntime(document: document, environment: DefaultEnvironment(strings: strings), libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func element(_ id: String, in runtime: LoomRuntime) -> Element? {
        var match: Element?
        runtime.root.forEachDescendant { element in
            if element.style.id == id { match = element }
        }
        return match
    }

    private func tap(_ id: String, in runtime: LoomRuntime) throws {
        let element = try XCTUnwrap(element(id, in: runtime), id)
        let action = try XCTUnwrap(element.style.onTap, id)
        runtime.perform(action: action, on: element)
        _ = runtime.flush()
    }

    private func menuItem(_ id: String, in calls: Calls) -> LoomRecord? {
        calls.menuItems.compactMap { item -> LoomRecord? in
            if case let .record(record) = item, record["id"] == .string(id) { return record }
            return nil
        }.first
    }

    func testPairingDecisionsAndRemoval() throws {
        let calls = Calls()
        let bridge: Value = ["available": true, "pairing": "Claude Code", "allowReady": true, "ticket": "request1",
                             "tools": [["name": "Codex", "date": "2026-12-03"]]]
        let runtime = try screen(project: .record([:]), bridge: bridge, calls: calls)
        try tap("denyTool", in: runtime)
        try tap("allowTool", in: runtime)
        try tap("pairedTools", in: runtime)
        try tap("removeTool:Codex", in: runtime)
        XCTAssertEqual(calls.actions, ["decidePairing request1 false", "decidePairing request1 true", "removeTool Codex"])
        let waiting: Value = ["available": true, "pairing": "Codex", "ticket": "request2", "replacing": true, "allowReady": false]
        let replacement = try screen(project: .record([:]), bridge: waiting, calls: Calls())
        XCTAssertTrue(try XCTUnwrap(element("allowTool", in: replacement)).style.disabled)
        let unavailable = try screen(project: .record([:]), calls: Calls())
        XCTAssertNil(element("pairedTools", in: unavailable))
        XCTAssertNil(element("allowTool", in: unavailable))
    }

    func testWelcome() throws {
        let calls = Calls()
        let runtime = try screen(project: .record([:]), errors: 0, calls: calls)
        for id in ["welcome", "welcomeTitle", "welcomeNew", "welcomeOpen", "recent", "project:dev.unread", "project:dev.clock"] {
            XCTAssertNotNil(element(id, in: runtime), id)
        }
        XCTAssertNil(element("editor", in: runtime))
        XCTAssertNil(element("navigator", in: runtime))
        try tap("welcomeOpen", in: runtime)
        try tap("welcomeNew", in: runtime)
        XCTAssertNotNil(element("template:panel", in: runtime))
        try tap("template:panel", in: runtime)
        runtime.set("newName", .string("My Panel"))
        try tap("create", in: runtime)
        XCTAssertNil(element("template:panel", in: runtime))
        try tap("project:dev.unread", in: runtime)
        XCTAssertEqual(calls.actions, ["linkFolder", "newProject panel My Panel", "openProject /p/unread"])

        calls.actions = []
        runtime.set("menuKey", .string("/p/unread"))
        for action in ["duplicate", "reveal", "export", "install", "open"] {
            XCTAssertTrue(runtime.handle("picked", [.string(action)]))
        }
        XCTAssertTrue(runtime.handle("picked", [.string("delete")]))
        XCTAssertEqual(calls.confirms, [])
        XCTAssertEqual(calls.actions, ["duplicate /p/unread", "reveal /p/unread", "export /p/unread", "install /p/unread", "openProject /p/unread", "delete /p/unread"])
    }

    func testToolbar() throws {
        let calls = Calls()
        let runtime = try screen(project: project(), calls: calls)
        for id in ["toolbar", "navigatorToggle", "run", "stop", "scheme", "status", "new", "library", "debugToggle", "assistantToggle", "navigator", "jumpBar", "editor", "debugArea"] {
            XCTAssertNotNil(element(id, in: runtime), id)
        }
        XCTAssertNil(element("assistant", in: runtime))
        XCTAssertTrue(runtime.handle("shortcut", [.string("assistant")]))
        _ = runtime.flush()
        XCTAssertNotNil(element("assistantOverlay", in: runtime))
        XCTAssertNotNil(element("assistant", in: runtime))
        XCTAssertTrue(runtime.handle("shortcut", [.string("escape")]))
        _ = runtime.flush()
        XCTAssertNil(element("assistant", in: runtime))
        try tap("assistantToggle", in: runtime)
        XCTAssertNotNil(element("assistant", in: runtime))
        try tap("run", in: runtime)
        try tap("stop", in: runtime)
        XCTAssertEqual(calls.actions, ["run", "stop"])
        try tap("navigatorToggle", in: runtime)
        XCTAssertNil(element("navigator", in: runtime))
        try tap("debugToggle", in: runtime)
        XCTAssertNil(element("debugArea", in: runtime))
        try tap("assistantToggle", in: runtime)
        XCTAssertNil(element("assistant", in: runtime))
        for name in ["navigator", "debug", "inspector"] {
            XCTAssertTrue(runtime.handle("shortcut", [.string(name)]))
            _ = runtime.flush()
        }
        XCTAssertNotNil(element("navigator", in: runtime))
        XCTAssertNotNil(element("debugArea", in: runtime))
        XCTAssertNotNil(element("assistant", in: runtime))
        calls.actions = []
        for name in ["run", "stop", "save"] {
            XCTAssertTrue(runtime.handle("shortcut", [.string(name)]))
        }
        XCTAssertEqual(calls.actions, ["run", "stop", "save"])
        XCTAssertTrue(runtime.handle("shortcut", [.string("new")]))
        _ = runtime.flush()
        XCTAssertNotNil(element("template:empty", in: runtime))
    }

    func testStatus() throws {
        let running = try screen(project: project(phase: "running"), errors: 0, calls: Calls())
        XCTAssertEqual(element("statusText", in: running)?.style.text, "Running")
        XCTAssertNil(element("statusErrors", in: running))
        let failed = try screen(project: project(phase: "failed"), errors: 2, calls: Calls())
        XCTAssertEqual(element("statusText", in: failed)?.style.text, "Failed — 2 errors")
        XCTAssertEqual(element("statusErrors", in: failed)?.style.text, "2")
        let ready = try screen(project: project(phase: "stopped"), errors: 0, calls: Calls())
        XCTAssertEqual(element("statusText", in: ready)?.style.text, "Ready")
        try tap("status", in: failed)
        XCTAssertNotNil(element("issueFile:documents/main.loom", in: failed))
        XCTAssertNotNil(element("issue:1", in: failed))
    }

    func testNavigator() throws {
        let calls = Calls()
        let runtime = try screen(project: project(), calls: calls)
        XCTAssertNotNil(element("projectRoot", in: runtime))
        XCTAssertNotNil(element("group:documents", in: runtime))
        try tap("file:plugin.json", in: runtime)
        try tap("nav:issues", in: runtime)
        XCTAssertNil(element("file:plugin.json", in: runtime))
        try tap("issue:0", in: runtime)
        try tap("nav:projects", in: runtime)
        XCTAssertNotNil(element("project:dev.clock", in: runtime))
        try tap("project:dev.clock", in: runtime)
        XCTAssertEqual(calls.actions, ["openFile plugin.json", "revealDiagnostic 0", "openProject /p/clock"])
    }

    func testSchemeAndDebugArea() throws {
        let calls = Calls()
        let runtime = try screen(project: project(), calls: calls)
        try tap("scheme", in: runtime)
        XCTAssertEqual(calls.menus, ["scheme"])
        XCTAssertEqual(menuItem("access:full", in: calls)?["checked"], .bool(true))
        XCTAssertNotNil(menuItem("access:app", in: calls))
        XCTAssertEqual(menuItem("grant:chats.read", in: calls)?["checked"], .bool(true))
        XCTAssertTrue(runtime.handle("scheme", [.string("access:user")]))
        XCTAssertTrue(runtime.handle("scheme", [.string("grant:chats.read")]))
        XCTAssertEqual(calls.actions, ["setAccess user", "setGrant chats.read false"])
        XCTAssertEqual(element("schemeLevel", in: runtime)?.style.text, "LoomDeveloper.AccessFull")
        XCTAssertNil(element("accessBadge", in: runtime))
        XCTAssertNotNil(element("diagnostic:0", in: runtime))
        try tap("scope:access", in: runtime)
        try tap("grant:chats.read", in: runtime)
        try tap("scope:errors", in: runtime)
        try tap("diagnostic:0", in: runtime)
        try tap("clearLog", in: runtime)
        XCTAssertEqual(Array(calls.actions.dropFirst(2)), ["setGrant chats.read false", "revealDiagnostic 0", "clearLog"])
    }

    func testManifest() throws {
        let calls = Calls()
        let runtime = try screen(project: project(file: "plugin.json"), calls: calls)
        XCTAssertNotNil(element("manifestEditor", in: runtime))
        XCTAssertNil(element("editor", in: runtime))
        XCTAssertEqual(element("field:id", in: runtime)?.style.text, "dev.unread")
        try tap("field:version", in: runtime)
        runtime.set("fieldText", .string("1.1.0"))
        XCTAssertTrue(runtime.handle("commitField"))
        XCTAssertEqual(calls.actions, ["setManifestField version 1.1.0"])
        try tap("manifestMode:json", in: runtime)
        XCTAssertNotNil(element("editor", in: runtime))
        XCTAssertNil(element("manifestEditor", in: runtime))
    }

    func testAppAccess() throws {
        let calls = Calls()
        let runtime = try screen(project: project(access: "app"), calls: calls)
        XCTAssertEqual(element("appNotice", in: runtime)?.style.text, "LoomDeveloper.AppNotice")
        XCTAssertEqual(element("appBadge", in: runtime)?.style.text, "LoomDeveloper.AppBadge")
        XCTAssertEqual(element("schemeLevel", in: runtime)?.style.text, "LoomDeveloper.AccessApp")
        XCTAssertTrue(runtime.handle("tool", [.string("projectMenu")]))
        XCTAssertEqual(calls.menus, ["picked"])
        XCTAssertEqual(menuItem("export", in: calls)?["enabled"], .bool(false))
    }

    func testScreens() throws {
        let calls = Calls()
        let welcome = try screen(project: .record([:]), errors: 0, calls: calls)
        try tap("welcomeScreens", in: welcome)
        XCTAssertNil(element("welcome", in: welcome))
        XCTAssertNotNil(element("screenGroup:ChatListUI", in: welcome))
        XCTAssertNil(element("screen:chat.list", in: welcome))
        try tap("screenGroup:ChatListUI", in: welcome)
        XCTAssertNotNil(element("screen:chat.list", in: welcome))
        try tap("screen:chat.list", in: welcome)
        welcome.set("navFilter", .string("settings"))
        _ = welcome.flush()
        XCTAssertNotNil(element("screen:settings.root", in: welcome))
        XCTAssertNil(element("screen:chat.list", in: welcome))
        try tap("screen:settings.root", in: welcome)
        XCTAssertEqual(calls.actions, ["openScreen chat.list", "openScreen settings.root"])

        let drafted = try screen(project: screenProject(draft: true, overridden: true), errors: 0, calls: Calls())
        XCTAssertEqual(element("statusText", in: drafted)?.style.text, "Not applied")
        XCTAssertEqual(element("schemeLevel", in: drafted)?.style.text, "Telegram screen")
        XCTAssertNotNil(element("projectRoot", in: drafted))
        try tap("nav:screens", in: drafted)
        XCTAssertNotNil(element("screen:chat.list", in: drafted))
        XCTAssertNil(element("screen:settings.root", in: drafted))
        let applied = try screen(project: screenProject(draft: false, overridden: true, phase: "running"), errors: 0, calls: Calls())
        XCTAssertEqual(element("statusText", in: applied)?.style.text, "Applied")
        let bundled = try screen(project: screenProject(draft: false, overridden: false), errors: 0, calls: Calls())
        XCTAssertEqual(element("statusText", in: bundled)?.style.text, "Bundled")

        let menuCalls = Calls()
        let runtime = try screen(project: screenProject(draft: true, overridden: true), errors: 0, calls: menuCalls)
        try tap("scheme", in: runtime)
        XCTAssertEqual(menuItem("revertDraft", in: menuCalls)?["enabled"], .bool(true))
        XCTAssertEqual(menuItem("revert", in: menuCalls)?["enabled"], .bool(true))
        XCTAssertNil(menuItem("access:full", in: menuCalls))
        XCTAssertTrue(runtime.handle("scheme", [.string("revertDraft")]))
        XCTAssertTrue(runtime.handle("scheme", [.string("revert")]))
        try tap("run", in: runtime)
        XCTAssertEqual(menuCalls.actions, ["discardDraft", "revert", "run"])
    }

    func testDemos() throws {
        let calls = Calls()
        let empty = try screen(project: .record([:]), errors: 0, demosPhase: "empty", calls: calls)
        try tap("welcomeDemos", in: empty)
        XCTAssertNil(element("welcome", in: empty))
        try tap("downloadDemos", in: empty)
        XCTAssertEqual(calls.actions, ["downloadDemos"])

        calls.actions = []
        let ready = try screen(project: .record([:]), errors: 0, calls: calls)
        try tap("welcomeDemos", in: ready)
        XCTAssertNil(element("downloadDemos", in: ready))
        try tap("demo:layout", in: ready)
        XCTAssertEqual(calls.actions, ["openDemo layout"])

        let demoCalls = Calls()
        let demo = try screen(project: demoProject(), errors: 0, calls: demoCalls)
        XCTAssertEqual(element("statusText", in: demo)?.style.text, "Read-only demo")
        XCTAssertEqual(element("schemeName", in: demo)?.style.text, "Stacks")
        XCTAssertEqual(element("schemeLevel", in: demo)?.style.text, "Demo · read-only")
        try tap("duplicateDemo", in: demo)
        try tap("scheme", in: demo)
        XCTAssertNotNil(menuItem("duplicateDemo", in: demoCalls))
        XCTAssertTrue(demo.handle("scheme", [.string("duplicateDemo")]))
        try tap("run", in: demo)
        XCTAssertEqual(demoCalls.actions, ["duplicateDemo", "duplicateDemo", "run"])
    }

    func testLibrary() throws {
        let calls = Calls()
        let runtime = try screen(project: project(), errors: 0, calls: calls)
        try tap("nav:library", in: runtime)
        XCTAssertNotNil(element("libraryQuery", in: runtime))
        XCTAssertNotNil(element("library:VStack", in: runtime))
        XCTAssertEqual(element("librarySignature", in: runtime)?.style.text, "VStack(spacing:) { … }")
        XCTAssertNotNil(element("libraryExample", in: runtime))
        try tap("libraryFilter:views", in: runtime)
        try tap("library:.padding", in: runtime)
        XCTAssertTrue(runtime.handle("insertLibrary", [.string(".padding")]))
        try tap("libraryInsert", in: runtime)
        XCTAssertTrue(runtime.handle("shortcut", [.string("library")]))
        XCTAssertEqual(calls.actions, ["searchLibrary  all", "searchLibrary  views", "selectLibrary .padding", "insertLibrary .padding", "insertLibrary VStack", "searchLibrary  views"])
    }

    func testPreview() throws {
        let plain = try screen(project: project(), errors: 0, calls: Calls())
        XCTAssertNil(element("preview", in: plain))
        XCTAssertNil(element("scope:state", in: plain))

        let calls = Calls()
        let runtime = try screen(project: screenProject(draft: true, overridden: false), errors: 0, preview: Self.livePreview, calls: calls)
        XCTAssertNotNil(element("preview", in: runtime))
        try tap("previewToggle", in: runtime)
        XCTAssertNil(element("preview", in: runtime))
        XCTAssertTrue(runtime.handle("shortcut", [.string("preview")]))
        _ = runtime.flush()
        XCTAssertNotNil(element("preview", in: runtime))
        try tap("restartPreview", in: runtime)

        try tap("scope:state", in: runtime)
        try tap("slot:count", in: runtime)
        XCTAssertNotNil(element("slotEditor", in: runtime))
        runtime.set("slotText", .string("5"))
        XCTAssertTrue(runtime.handle("commitSlot"))
        _ = runtime.flush()
        XCTAssertNil(element("slotEditor", in: runtime))

        try tap("scope:events", in: runtime)
        XCTAssertNotNil(element("event:0", in: runtime))
        try tap("clearLog", in: runtime)
        try tap("scope:tree", in: runtime)
        XCTAssertNotNil(element("tree:1", in: runtime))
        XCTAssertEqual(calls.actions, ["restartPreview", "setPreviewState count 5", "clearEvents"])

        let demo = try screen(project: demoProject(), errors: 0, preview: Self.livePreview, calls: Calls())
        XCTAssertNotNil(element("preview", in: demo))
    }

    func testExternalRun() throws {
        let calls = Calls()
        let runtime = try screen(project: project(), calls: calls)
        XCTAssertTrue(runtime.handle("externalRun", [.string("/p/unread")]))
        XCTAssertTrue(runtime.handle("externalRun", [.string("/p/other")]))
        XCTAssertEqual(calls.actions, ["run", "openProject /p/other", "run"])
    }

    func testUndo() throws {
        let calls = Calls()
        let runtime = try screen(project: project(), toast: .record(["text": .string("Deleted row.loom"), "undo": .bool(true)]), calls: calls)
        XCTAssertEqual(element("toastText", in: runtime)?.style.text, "Deleted row.loom")
        try tap("toastUndo", in: runtime)
        runtime.set("menuFile", .string("documents/main.loom"))
        XCTAssertTrue(runtime.handle("fileMenu", [.string("duplicate")]))
        XCTAssertTrue(runtime.handle("fileMenu", [.string("rename")]))
        _ = runtime.flush()
        XCTAssertNotNil(element("fileNameField", in: runtime))
        runtime.set("fileName", .string("home.loom"))
        XCTAssertTrue(runtime.handle("renameFile"))
        XCTAssertTrue(runtime.handle("fileMenu", [.string("delete")]))
        XCTAssertEqual(calls.confirms, [])
        XCTAssertEqual(calls.actions, ["undo", "duplicateFile documents/main.loom", "renameFile documents/main.loom home.loom", "removeFile documents/main.loom"])
        let plain = try screen(project: project(), toast: .record(["text": .string("Undo: Remove Entry menu"), "undo": .bool(false)]), calls: Calls())
        XCTAssertNil(element("toastUndo", in: plain))
        XCTAssertNil(element("toast", in: try screen(project: project(), calls: Calls())))
    }

    func testSaveIndicator() throws {
        let calls = Calls()
        let edited = try screen(project: project(phase: "running", dirty: true), errors: 0, calls: calls)
        XCTAssertNotNil(element("dirty", in: edited))
        XCTAssertNotNil(element("dirty:documents/main.loom", in: edited))
        XCTAssertTrue(edited.handle("shortcut", [.string("save")]))
        XCTAssertEqual(calls.actions, ["save"])
        let saved = try screen(project: project(phase: "running", dirty: false), errors: 0,
                               flash: .record(["text": .string("Saved main.loom"), "kind": .string("saved")]), calls: Calls())
        XCTAssertEqual(element("flash", in: saved)?.style.text, "Saved main.loom")
        XCTAssertNil(element("statusText", in: saved))
        XCTAssertNil(element("dirty", in: saved))
        XCTAssertNil(element("dirty:documents/main.loom", in: saved))
        let failed = try screen(project: project(dirty: true), errors: 0,
                                flash: .record(["text": .string("Couldn't save main.loom: disk full"), "kind": .string("error")]), calls: Calls())
        XCTAssertEqual(element("flash", in: failed)?.style.text, "Couldn't save main.loom: disk full")
        XCTAssertNotNil(element("dirty", in: failed))
        let after = try screen(project: project(phase: "running"), errors: 0, calls: Calls())
        XCTAssertEqual(element("statusText", in: after)?.style.text, "Running")
    }
}
