import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class AIAssistantSidebarFlowTests: XCTestCase {
    private final class Sidebar {
        private(set) var runtime: LoomRuntime!
        var update: ((Value) -> Void)?
        var calls: [(String, [Value])] = []
        var replies: [String: LoomCall] = [:]
        var menu: [LoomMenuItem] = []

        init(inTab: Bool = true, limit: Int = 10) throws {
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let path = "AIAssistantUI/Sources/AIAssistantUI/Loom/ai.sidebar.loom"
            let source = try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
            let libraries = LoomTelegramLibraries.registry()
            let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
            libraries.implementSource("assistantSidebar.state") { [weak self] _, _, update in
                self?.update = update
                update(Self.data())
                return {}
            }
            libraries.implement("assistantSidebar.symbol") { args in
                .record(["image": args[0], "w": .int(12), "h": .int(12)])
            }
            for name in ["assistantSidebar.search", "assistantSidebar.saveLayout", "assistantSidebar.dragSection", "assistantSidebar.request", "ui.confirm", "ui.info", "ui.done"] {
                libraries.implementAction(name) { [weak self] args, call in
                    let key = name == "assistantSidebar.request" ? args[0].text : name
                    self?.calls.append((key, name == "assistantSidebar.request" ? Array(args.dropFirst()) : args))
                    self?.replies[key] = call
                }
            }
            libraries.implementAction("ui.menu") { [weak self] args, call in
                self?.menu = LoomMenuItem.parse(args[1])
                self?.replies["ui.menu"] = call
            }
            runtime = LoomRuntime(document: document, initialState: ["inTab": .bool(inTab), "limit": .int(limit)], libraries: libraries, trust: .app)
            runtime.activateSources()
            _ = runtime.flush()
        }

        static func data(results: [Value] = []) -> Value {
            let first: Value = .record(["id": .int(1), "title": .string("First"), "kind": .string("chat"), "unread": .int(1), "pinned": .bool(true)])
            let second: Value = .record(["id": .int(2), "title": .string("Second"), "kind": .string("chat"), "project": .string("Work"), "listed": .bool(true)])
            let project: Value = .record(["id": .string("Work"), "title": .string("Work"), "kind": .string("project"), "chats": .list([second])])
            let agent: Value = .record(["id": .int(3), "title": .string("Researcher"), "kind": .string("agent")])
            let group: Value = .record(["id": .int(4), "title": .string("Research group"), "kind": .string("group"), "busy": .bool(true)])
            let running: Value = .record(["id": .int(5), "title": .string("Running"), "kind": .string("task"), "status": .string("running"), "seconds": .int(2)])
            let finished: Value = .record(["id": .int(6), "title": .string("Finished"), "kind": .string("task"), "status": .string("finished"), "seconds": .int(90)])
            let automation: Value = .record(["id": .int(7), "title": .string("Scheduled"), "kind": .string("automation"), "paused": .bool(true)])
            let hook: Value = .record(["id": .int(8), "title": .string("Hook"), "kind": .string("hook"), "paused": .bool(false)])
            return .record([
                "current": .int(2), "fresh": .int(2), "currentAgent": .int(3), "results": .list(results), "groupsSupported": .bool(true),
                "sections": .record(["pinned": .list([first]), "projects": .list([project]), "groups": .list([group]), "recents": .list([first, second]), "agents": .list([agent]), "tasks": .list([running, finished]), "automations": .list([automation]), "hooks": .list([hook])]),
            ])
        }

        func row(_ id: String, in parent: Element? = nil) -> Element? {
            guard let element = parent ?? runtime.root else { return nil }
            if element.style.id == id { return element }
            for child in element.children {
                if let match = row(id, in: child) { return match }
            }
            return nil
        }

        func tap(_ id: String) throws {
            func tappable(_ element: Element) -> Element? {
                if element.style.onTap != nil { return element }
                return element.children.lazy.compactMap(tappable).first
            }
            let target = try XCTUnwrap(row(id).flatMap(tappable))
            runtime.perform(action: try XCTUnwrap(target.style.onTap), on: target)
            _ = runtime.flush()
        }

        func rightClick(_ id: String) throws {
            let target = try XCTUnwrap(row(id))
            runtime.perform(action: try XCTUnwrap(target.style.onMenu), on: target)
            _ = runtime.flush()
        }

        func choose(_ operation: String, in items: [LoomMenuItem]? = nil) throws {
            let item = try XCTUnwrap((items ?? menu).first {
                guard case let .record(fields) = $0.reply else { return false }
                return fields["operation"] == .string(operation)
            })
            reply("ui.menu", "menuPicked", [item.reply])
        }

        func reply(_ capability: String, _ event: String, _ arguments: [Value] = []) {
            guard let call = replies[capability] else {
                XCTFail("No call to \(capability) to reply to")
                return
            }
            call.send(event, arguments)
            let drained = XCTestExpectation(description: event)
            DispatchQueue.main.async { drained.fulfill() }
            XCTAssertEqual(XCTWaiter.wait(for: [drained], timeout: 2), .completed)
            _ = runtime.flush()
        }

        func handle(_ event: String, _ arguments: [Value] = []) {
            XCTAssertTrue(runtime.handle(event, arguments))
            _ = runtime.flush()
        }

        func assertLast(_ operation: String, _ args: [Value], file: StaticString = #filePath, line: UInt = #line) {
            XCTAssertEqual(calls.last?.0, operation, file: file, line: line)
            XCTAssertEqual(calls.last?.1, args, file: file, line: line)
        }
    }

    func testOpeningRowsAndToolbarActions() throws {
        let sidebar = try Sidebar()
        XCTAssertNil(sidebar.row("search"))
        for (id, operation, value) in [
            ("new-chat", "newChat", Value.null), ("pinned:1", "openChat", .int(1)),
            ("groups:4", "openChat", .int(4)), ("agents:3", "openAgent", .int(3)),
            ("tasks:5", "showTask", .int(5)), ("automations:7", "showAutomation", .int(7)), ("hooks:8", "showHook", .int(8)),
        ] {
            try sidebar.tap(id)
            sidebar.assertLast(operation, [value])
        }
        try sidebar.tap("new-agent")
        sidebar.assertLast("editAgent", [])
        try sidebar.tap("new-group")
        sidebar.assertLast("newGroup", [])
        try sidebar.tap("clear-tasks")
        sidebar.assertLast("clearTasks", [])
        let finished = try XCTUnwrap(sidebar.row("tasks:6"))
        sidebar.runtime.perform(action: try XCTUnwrap(finished.style.onHover), on: finished, arguments: [.bool(true)])
        _ = sidebar.runtime.flush()
        try sidebar.tap("remove:6")
        sidebar.assertLast("removeTask", [.int(6), .bool(true)])
        sidebar.handle("temporary")
        sidebar.assertLast("temporary", [])
        sidebar.handle("shortcuts")
        sidebar.assertLast("shortcuts", [])
        XCTAssertFalse(sidebar.calls.contains { $0.0 == "ui.done" })
    }

    func testSearchAndStandaloneCompletion() throws {
        let sidebar = try Sidebar(inTab: false)
        XCTAssertNotNil(sidebar.row("search"))
        try sidebar.tap("shortcuts")
        sidebar.assertLast("shortcuts", [])
        sidebar.handle("search", [.string("first")])
        sidebar.assertLast("assistantSidebar.search", [.string("first")])
        XCTAssertNil(sidebar.row("new-chat"))
        sidebar.update?(Sidebar.data(results: [.record(["id": .int(1), "title": .string("First"), "kind": .string("chat")])]))
        _ = sidebar.runtime.flush()
        XCTAssertNotNil(sidebar.row("results:1"))
        try sidebar.tap("results:1")
        XCTAssertEqual(sidebar.calls.suffix(2).map(\.0), ["ui.done", "openChat"])
        sidebar.handle("search", [.string("")])
        XCTAssertEqual(sidebar.runtime.value(of: "query"), .string(""))
        XCTAssertNotNil(sidebar.row("new-chat"))
    }

    func testCollapsingExpansionAndDraggingSections() throws {
        let sidebar = try Sidebar(limit: 1)
        XCTAssertNil(sidebar.row("recents:2"))
        try sidebar.tap("more:recents")
        XCTAssertEqual(sidebar.runtime.value(of: "expanded"), .list([.string("recents")]))
        XCTAssertNotNil(sidebar.row("recents:2"))
        try sidebar.tap("projects:Work")
        XCTAssertNil(sidebar.row("project:Work:2"))
        try sidebar.tap("projects:Work")
        XCTAssertNotNil(sidebar.row("project:Work:2"))
        try sidebar.tap("compose:Work")
        sidebar.assertLast("newChat", [.string("Work")])
        try sidebar.tap("section:agents")
        XCTAssertNil(sidebar.row("agents:3"))
        XCTAssertEqual(sidebar.runtime.value(of: "collapsed"), .list([.string("section:agents")]))
        sidebar.handle("sectionDrag", [.record(["section": .string("agents"), "width": .int(300), "height": .int(44), "y": .int(5)])])
        sidebar.handle("sectionDrop", [.string("agents"), .string("pinned")])
        XCTAssertEqual(sidebar.runtime.value(of: "drag"), .null)
        XCTAssertEqual(sidebar.runtime.value(of: "order")?.asList?.first, .string("agents"))
        XCTAssertEqual(sidebar.calls.last?.0, "assistantSidebar.saveLayout")
    }

    func testMenusAndConfirmedOperations() throws {
        let sidebar = try Sidebar()
        try sidebar.rightClick("pinned:1")
        try sidebar.choose("pin")
        sidebar.assertLast("pin", [.int(1), .bool(false)])
        let submenu = try XCTUnwrap(sidebar.menu.first { !$0.submenu.isEmpty }).submenu
        try sidebar.choose("move", in: submenu)
        sidebar.assertLast("move", [.int(1), .string("Work")])
        try sidebar.choose("deleteChat")
        XCTAssertEqual(sidebar.calls.last?.0, "ui.confirm")
        sidebar.reply("ui.confirm", "confirmed")
        sidebar.assertLast("deleteChat", [.int(1)])
        XCTAssertEqual(sidebar.runtime.value(of: "confirmation"), .null)

        try sidebar.rightClick("section:recents")
        try sidebar.choose("deleteRecents")
        sidebar.reply("ui.confirm", "confirmed")
        sidebar.assertLast("deleteRecents", [.list([.int(1)])])
        try sidebar.rightClick("agents:3")
        try sidebar.choose("agentRemovalInfo")
        sidebar.assertLast("agentRemovalInfo", [.int(3), .null])
        sidebar.reply("agentRemovalInfo", "removalInfo", [.int(3), .string("A routine will stop")])
        sidebar.reply("ui.confirm", "confirmed")
        sidebar.assertLast("deleteAgent", [.int(3)])
        try sidebar.rightClick("hooks:8")
        try sidebar.choose("pauseHook")
        sidebar.assertLast("pauseHook", [.int(8), .bool(true)])
        sidebar.handle("sidebarError", [.string("Unable to pause")])
        sidebar.assertLast("ui.info", [.string("Unable to pause")])
    }

    func testProjectNamingAndGroupRenameKeepTheirIntents() throws {
        let sidebar = try Sidebar()
        try sidebar.tap("new-project")
        XCTAssertEqual(sidebar.calls.last?.0, "askName")
        sidebar.reply("askName", "nameEntered", [.string("Travel")])
        sidebar.assertLast("addProject", [.string("Travel"), .bool(true)])
        sidebar.reply("addProject", "projectAdded", [.string("Travel"), .bool(true)])
        sidebar.assertLast("newChat", [.string("Travel")])

        try sidebar.rightClick("pinned:1")
        let submenu = try XCTUnwrap(sidebar.menu.first { !$0.submenu.isEmpty }).submenu
        try sidebar.choose("moveToNewProject", in: submenu)
        sidebar.reply("askName", "nameEntered", [.string("Home")])
        sidebar.assertLast("move", [.int(1), .string("Home")])
        sidebar.reply("addProject", "projectAdded", [.string("Home"), .null])
        sidebar.assertLast("move", [.int(1), .string("Home")])

        try sidebar.rightClick("groups:4")
        try sidebar.choose("nameGroup")
        sidebar.reply("askName", "nameEntered", [.string("New group title")])
        sidebar.assertLast("renameGroup", [.int(4), .string("New group title")])
        XCTAssertEqual(sidebar.runtime.value(of: "naming"), .null)
    }
}
