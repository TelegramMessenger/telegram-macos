import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class AIAgentProfileFlowTests: XCTestCase {
    private func source(_ name: String) throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("AIAssistantUI/Sources/AIAssistantUI/Loom/\(name).loom"), encoding: .utf8)
    }

    private func find(_ id: String, in root: Element) -> Element? {
        if root.style.id == id { return root }
        for child in root.children {
            if let hit = find(id, in: child) { return hit }
        }
        return nil
    }

    private func texts(in element: Element) -> [String] {
        var result: [String] = []
        func visit(_ e: Element) {
            if e.kind == .text { result.append(e.style.text) }
            e.children.forEach(visit)
        }
        visit(element)
        return result
    }

    private func drain() {
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }

    private func makeProfileRecord(
        id: Int = 1,
        name: String = "Researcher",
        role: String = "Finds sources",
        instructionsPreview: String = "Verify claims.",
        speed: String = "fast",
        chatList: Bool = true,
        loaded: Bool = true,
        routines: [Value] = [],
        groups: [Value] = [],
        loadError: Value = .string("")
    ) -> Value {
        .record([
            "ready": .bool(true),
            "id": .int(id),
            "name": .string(name),
            "role": .string(role),
            "avatar": .string("agentAvatar:🦉:2:1:1"),
            "animation": .string(""),
            "instructionsPreview": .string(instructionsPreview),
            "speed": .string(speed),
            "accessLevel": .string("ask"),
            "folderCount": .int(2),
            "chatList": .bool(chatList),
            "loaded": .bool(loaded),
            "routines": .list(routines),
            "groups": .list(groups),
            "loadError": loadError,
        ])
    }

    private func groupRecord(id: Int, name: String, memberCount: Int, isLead: Bool, onlyMember: Bool = false) -> Value {
        .record([
            "id": .int(id),
            "name": .string(name),
            "avatar": .string("agentAvatar:🚀:7:2:2"),
            "memberCount": .int(memberCount),
            "isLead": .bool(isLead),
            "onlyMember": .bool(onlyMember),
        ])
    }

    func testProfileActionsMenusAndConfirmations() throws {
        let libraries = LoomTelegramLibraries.registry()
        var calls: [String] = []
        var menus: [(event: String, items: [LoomMenuItem])] = []
        var confirms: [(event: String, title: String, text: String, button: String)] = []
        var infos: [String] = []
        var menuReplies: [Value] = []
        var confirmAccept = true
        var failNext = false

        let routines: [Value] = [
            .record(["key": "a1", "title": "Morning Digest", "kind": "schedule", "everyMinutes": 60, "symbol": "clock", "iconWidth": 16, "paused": false]),
            .record(["key": "h2", "title": "Reply Helper", "kind": "hook", "event": "message_received", "chatCount": 0, "symbol": "bolt", "iconWidth": 16, "paused": true]),
        ]
        let groups = [
            groupRecord(id: 10, name: "Launch Crew", memberCount: 1, isLead: true, onlyMember: true),
            groupRecord(id: 11, name: "Editorial", memberCount: 3, isLead: false, onlyMember: false),
        ]
        let record = makeProfileRecord(routines: routines, groups: groups)

        libraries.implementSource("aiAgentProfile.state") { _, _, update in
            update(record)
            return {}
        }
        libraries.implementAction("aiAgentProfile.message") { _, _ in calls.append("message") }
        libraries.implementAction("aiAgentProfile.edit") { _, _ in calls.append("edit") }
        libraries.implementAction("aiAgentProfile.openRoutine") { args, _ in calls.append("openRoutine:\(args[0].text)") }
        libraries.implementAction("aiAgentProfile.toggleRoutine") { args, call in
            calls.append("toggleRoutine:\(args[1].text)")
            if failNext { failNext = false; call.send(args[0].text, [.string("toggle failed")]) }
        }
        libraries.implementAction("aiAgentProfile.removeRoutine") { args, _ in calls.append("removeRoutine:\(args[1].text)") }
        libraries.implementAction("aiAgentProfile.addRoutine") { _, _ in calls.append("addRoutine") }
        libraries.implementAction("aiAgentProfile.editInstructions") { _, _ in calls.append("editInstructions") }
        libraries.implementAction("aiAgentProfile.setSpeed") { args, call in
            calls.append("setSpeed:\(args[1].text)")
            if failNext { failNext = false; call.send(args[0].text, [.string("speed failed")]) }
        }
        libraries.implementAction("aiAgentProfile.openAccess") { _, _ in calls.append("openAccess") }
        libraries.implementAction("aiAgentProfile.toggleChatList") { _, _ in calls.append("toggleChatList") }
        libraries.implementAction("aiAgentProfile.openGroup") { args, _ in calls.append("openGroup:\(args[0].asInt ?? -1)") }
        libraries.implementAction("aiAgentProfile.delete") { args, _ in calls.append("delete:\(args[0].text)") }
        libraries.implementAction("ui.menu") { args, call in
            menus.append((args[0].text, LoomMenuItem.parse(args[1])))
            if !menuReplies.isEmpty {
                let reply = menuReplies.removeFirst()
                call.send(args[0].text, [reply])
            }
        }
        libraries.implementAction("ui.confirm") { args, call in
            confirms.append((args[0].text, args[1].text, args[2].text, args[3].text))
            if confirmAccept {
                call.send(args[0].text, [])
            }
        }
        libraries.implementAction("ui.info") { args, _ in infos.append(args[0].text) }

        let doc = try Document(data: LoomCompiler.compile(try source("ai.agent.profile"), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: aiAssistantLoomModules).encoded())
        XCTAssertEqual(doc.title, "AIAgent.ProfileController.Title")
        let english = DefaultEnvironment(strings: [
            "AIAssistant.SafetyController.AskBeforeEveryChange": "Ask before every change",
            "AIAssistant.SafetyController.Folders_other": "%1$d folders",
            "AIRoutine.EditorController.EveryHour": "Every hour",
        ])
        let runtime = LoomRuntime(document: doc, environment: english, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()

        func tap(_ id: String) throws {
            let e = try XCTUnwrap(find(id, in: runtime.root), id)
            runtime.perform(action: try XCTUnwrap(e.style.onTap, id), on: e)
            _ = runtime.flush()
            drain()
        }
        func menu(_ id: String) throws {
            let e = try XCTUnwrap(find(id, in: runtime.root), id)
            runtime.perform(action: try XCTUnwrap(e.style.onMenu, id), on: e)
            _ = runtime.flush()
            drain()
        }

        for id in ["action.bubble.left.fill", "action.pencil", "action.ellipsis", "routine.a1", "routine.a1.switch", "routine.h2", "add_routine", "instructions", "speed", "access", "chat_list", "group.10", "group.11", "delete"] {
            XCTAssertNotNil(find(id, in: runtime.root), id)
        }

        XCTAssertTrue(texts(in: try XCTUnwrap(find("access", in: runtime.root))).contains("Ask before every change · 2 folders"))
        XCTAssertTrue(texts(in: try XCTUnwrap(find("routine.a1", in: runtime.root))).contains("Every hour"))
        try tap("action.bubble.left.fill")
        try tap("action.pencil")
        try tap("routine.a1")
        failNext = true
        try tap("routine.a1.switch")
        try tap("add_routine")
        try tap("instructions")
        menuReplies = [.string("fast"), .string("deep")]
        try tap("speed")
        try tap("speed")
        try tap("access")
        try tap("chat_list")
        try tap("group.10")

        menuReplies = [.string("edit"), .string("toggle"), .string("delete")]
        try menu("routine.h2")
        try menu("routine.h2")
        try menu("routine.h2")

        menuReplies = [.string("access"), .string("chatList"), .string("delete")]
        try tap("action.ellipsis")
        try tap("action.ellipsis")
        try tap("action.ellipsis")

        confirmAccept = false
        try tap("delete")

        XCTAssertEqual(calls, [
            "message",
            "edit",
            "openRoutine:a1",
            "toggleRoutine:a1",
            "addRoutine",
            "editInstructions",
            "setSpeed:deep",
            "openAccess",
            "toggleChatList",
            "openGroup:10",
            "openRoutine:h2",
            "toggleRoutine:h2",
            "removeRoutine:h2",
            "openAccess",
            "toggleChatList",
            "delete:actionFailed",
        ])
        XCTAssertEqual(infos, ["toggle failed"])
        XCTAssertEqual(menus.first?.items.map(\.reply), [.string("auto"), .string("fast"), .string("deep")])
        XCTAssertEqual(menus[2].items.map(\.icon), ["menu_edit", "menu_play", nil, "menu_delete"])
        XCTAssertEqual(menus[5].items.map(\.icon), ["menu_lock", "menu_folder", nil, "menu_delete"])
        XCTAssertEqual(menus[5].items[1].title, "AIAgent.ProfileController.HideFromChatList")
        XCTAssertEqual(confirms.count, 3)
        XCTAssertEqual(confirms[0].title, "AIAgent.ProfileController.DeleteHook")
        XCTAssertEqual(confirms[1].title, "AIAgent.ProfileController.DeleteAgent")
        XCTAssertTrue(confirms[1].text.contains("AIAgent.ProfileController.RemovedItems"))
        XCTAssertTrue(confirms[1].text.contains("AIAgent.ProfileController.EmptyGroupsDeleted_other"))
    }

    func testEmptyLoadingStatesAndLoadError() throws {
        let libraries = LoomTelegramLibraries.registry()
        var infos: [String] = []
        var push: ((Value) -> Void)?
        libraries.implementSource("aiAgentProfile.state") { _, _, update in
            push = update
            update(self.makeProfileRecord(instructionsPreview: "", speed: "auto", chatList: false, loaded: false, routines: [], groups: []))
            return {}
        }
        libraries.implementAction("ui.info") { args, _ in infos.append(args[0].text) }

        let doc = try Document(data: LoomCompiler.compile(try source("ai.agent.profile"), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: aiAssistantLoomModules).encoded())
        let runtime = LoomRuntime(document: doc, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()

        XCTAssertNil(find("group.10", in: runtime.root))
        XCTAssertTrue(texts(in: runtime.root).contains("AIAgent.ProfileController.RoutinesInfo"))
        XCTAssertTrue(texts(in: runtime.root).contains("AIAgent.ProfileController.NotSet"))

        push?(makeProfileRecord(instructionsPreview: "", speed: "auto", chatList: false, loaded: true, routines: [], groups: [], loadError: .record(["kind": .string("agent"), "message": .string("offline")])))
        _ = runtime.flush()
        drain()
        XCTAssertTrue(texts(in: runtime.root).contains("AIAgent.ProfileController.NoRoutines"))
        XCTAssertEqual(infos, ["offline"])

        push?(makeProfileRecord(instructionsPreview: "", speed: "auto", chatList: false, loaded: true, routines: [], groups: [], loadError: .record(["kind": .string("agent"), "message": .string("offline")])))
        _ = runtime.flush()
        drain()
        XCTAssertEqual(infos, ["offline"])
    }

    func testInstructionsEditorValidatesAndSaves() throws {
        let libraries = LoomTelegramLibraries.registry()
        var shakes: [String] = []
        var infos: [String] = []
        var doneValues: [Value] = []
        var savedCalls: [(Int, String, String)] = []
        var nextError = "save failed"

        libraries.implementAction("ui.shake") { args, _ in shakes.append(args[0].text) }
        libraries.implementAction("ui.info") { args, _ in infos.append(args[0].text) }
        libraries.implementAction("ui.done") { args, _ in doneValues.append(args.first ?? .null) }
        libraries.implementAction("ai.saveAgent") { args, call in
            savedCalls.append((args[1].asInt ?? -1, args[2].text, args[3].text))
            if !nextError.isEmpty {
                let err = nextError
                nextError = ""
                call.send(args[0].text, [.record(["kind": "agent", "message": .string(err)]), .null])
            } else {
                call.send(args[0].text, [.string(""), .record(["id": args[1], "name": args[2], "instructions": args[3]])])
            }
        }

        let doc = try Document(data: LoomCompiler.compile(try source("ai.agent.instructions"), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: aiAssistantLoomModules).encoded())
        XCTAssertEqual(doc.title, "AIAgent.ProfileController.Instructions")
        let runtime = LoomRuntime(document: doc, initialState: ["agentId": .int(7), "name": .string("Researcher"), "instructions": .string("   ")], libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()

        let save = try XCTUnwrap(find("save", in: runtime.root))
        runtime.perform(action: try XCTUnwrap(save.style.onTap), on: save)
        _ = runtime.flush()
        drain()
        XCTAssertEqual(shakes, ["instructions"])
        XCTAssertTrue(savedCalls.isEmpty)

        runtime.set("instructions", .string("  Be concise.  "))
        _ = runtime.flush()
        XCTAssertTrue(runtime.handle("submit", [.string("instructions")]))
        _ = runtime.flush()
        drain()
        XCTAssertEqual(infos, ["save failed"])
        XCTAssertTrue(doneValues.isEmpty)

        let saveAgain = try XCTUnwrap(find("save", in: runtime.root))
        runtime.perform(action: try XCTUnwrap(saveAgain.style.onTap), on: saveAgain)
        _ = runtime.flush()
        drain()
        XCTAssertEqual(savedCalls.count, 2)
        XCTAssertEqual(savedCalls[1].0, 7)
        XCTAssertEqual(savedCalls[1].1, "Researcher")
        XCTAssertEqual(savedCalls[1].2, "Be concise.")
        XCTAssertEqual(doneValues.count, 1)
    }
}
