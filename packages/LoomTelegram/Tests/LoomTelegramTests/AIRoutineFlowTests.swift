import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

final class AIRoutineFlowTests: XCTestCase {
    private final class Recorder {
        var calls: [String] = []
        var menus: [Value] = []
        var saves: [[Value]] = []
        var results: [Value] = []
        var replies: [String: LoomCall] = [:]
    }

    private final class Harness {
        let runtime: LoomRuntime
        private let r = Recorder()
        var calls: [String] { r.calls }
        var menus: [Value] { r.menus }
        var saves: [[Value]] { r.saves }
        var results: [Value] { r.results }

        init(state: [String: Value]) throws {
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let source = try String(contentsOf: root.appendingPathComponent("AIAssistantUI/Sources/AIAssistantUI/Loom/ai.routine.loom"), encoding: .utf8)
            let libraries = LoomTelegramLibraries.registry()
            let r = self.r
            libraries.implementAction("ui.shake") { args, _ in r.calls.append("shake " + args[0].text) }
            libraries.implementAction("ui.info") { args, _ in r.calls.append("info " + args[0].text) }
            libraries.implementAction("ui.done") { args, _ in r.results.append(args.first ?? .null) }
            libraries.implementAction("ui.menu") { args, call in r.menus.append(args[1]); r.replies[args[0].text] = call }
            libraries.implementAction("ui.confirm") { args, call in r.calls.append("confirm " + args[1].text + " | " + args[2].text + " | " + args[3].text); r.replies[args[0].text] = call }
            libraries.implementAction("ui.pickDate") { args, call in r.calls.append("pickDate \(args[1].text) \(args[4].text)"); r.replies[args[0].text] = call }
            libraries.implementAction("ai.pickChat") { args, call in r.calls.append("pickChat"); r.replies[args[0].text] = call }
            libraries.implementAction("ai.saveRoutine") { args, call in r.saves.append(args); r.replies[args[0].text] = call }
            libraries.implement("format.dateTime") { args in .string("at \(args[0].asInt ?? -1)") }
            let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: aiAssistantLoomModules).encoded())
            XCTAssertThrowsError(try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .user, modules: aiAssistantLoomModules), "saving a routine needs app trust")
            let english = DefaultEnvironment(strings: [
                "AIRoutine.EditorController.Repeat": "Repeat", "AIRoutine.EditorController.Check": "Check", "AIRoutine.EditorController.Checks": "CHECKS",
                "AIRoutine.EditorController.Once": "Once", "AIRoutine.EditorController.EveryDay": "Every day",
                "AIRoutine.EditorController.EveryMinutes_other": "Every %1$d minutes",
                "AIRoutine.EditorController.NextRun": "Next Run", "AIRoutine.EditorController.RunsAt": "Runs At", "AIRoutine.EditorController.Done": "Done",
                "AIRoutine.EditorController.Save": "Save", "AIRoutine.EditorController.Saving": "Saving…", "AIRoutine.EditorController.Remove": "Remove",
                "AIRoutine.EditorController.ChatIdentifier": "Chat %1$@", "AIRoutine.EditorController.ChooseChats": "Choose Every Chat or add at least one chat.",
                "AIRoutine.EditorController.WatchesForNewMessages": "Watches %1$@ for new messages.", "AIAgent.ProfileController.DeleteHook": "Delete Hook",
                "AIAgent.ProfileController.RoutineStops": "\"%1$@\" will stop running.", "AIAgent.ProfileController.Delete": "Delete",
            ])
            runtime = LoomRuntime(document: doc, environment: english, initialState: state, libraries: libraries, trust: .app)
        }

        func refresh() {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }

        func reset() { r.calls = []; r.menus = [] }

        func find(_ id: String) -> Element? {
            _ = runtime.flush()
            var found: Element?
            func visit(_ e: Element) { if found == nil { if e.style.id == id { found = e } else { e.children.forEach(visit) } } }
            visit(runtime.root)
            return found
        }

        func texts(_ id: String) -> [String] {
            var out: [String] = []
            func visit(_ e: Element) { if !e.style.text.isEmpty { out.append(e.style.text) }; e.children.forEach(visit) }
            if let e = find(id) { visit(e) }
            return out
        }

        func tap(_ id: String) throws {
            let row = try XCTUnwrap(find(id), id)
            runtime.perform(action: try XCTUnwrap(row.style.onTap, id), on: row)
            refresh()
        }

        func menu(_ id: String) throws {
            let row = try XCTUnwrap(find(id), id)
            runtime.perform(action: try XCTUnwrap(row.style.onMenu, id), on: row)
            refresh()
        }

        func reply(_ event: String, _ args: [Value]) {
            r.replies[event]?.send(event, args)
            refresh()
        }
    }

    private func schedule(every: Int = 1440, next: Double = 1_800_000_000.5) -> [String: Value] {
        let routine: Value = .record(["kind": .string("schedule"), "id": .int(4), "title": .string("Digest"), "instructions": .string("Sum up"), "everyMinutes": .int(every), "nextRun": .double(next)])
        return ["routine": routine, "name": .string("Digest"), "instructions": .string("Sum up"), "everyMinutes": .int(every), "nextRun": .double(next)]
    }

    private func record(_ value: Value) -> LoomRecord? {
        guard case let .record(fields) = value else { return nil }
        return fields
    }

    func testScheduleValidatesSavesAndHandsTheSavedRoutineBack() throws {
        let h = try Harness(state: schedule())
        XCTAssertEqual(h.texts("repeat"), ["Repeat", "Every day"])
        XCTAssertEqual(h.texts("next_run").prefix(2), ["Next Run", "at 1800000000"])

        h.runtime.set("name", .string("  "))
        XCTAssertTrue(h.runtime.handle("submit", [.string("instructions")]))
        h.refresh()
        XCTAssertEqual(h.calls, ["shake title"])
        h.runtime.set("name", .string(" Morning "))
        h.runtime.set("instructions", .string("\n"))
        try h.tap("save")
        XCTAssertEqual(h.calls, ["shake title", "shake instructions"])
        XCTAssertTrue(h.saves.isEmpty)

        try h.tap("repeat")
        try h.menu("repeat")
        XCTAssertEqual(h.menus.count, 2, "click and right click both open the interval menu")
        XCTAssertEqual(h.menus.first, h.menus.last)
        let menu = try XCTUnwrap(h.menus.first?.asList)
        XCTAssertEqual(menu.compactMap { record($0)?["id"]?.asInt }, [0, 60, 120, 360, 720, 1440, 10080])
        XCTAssertEqual(menu.first.flatMap(record)?["title"], .string("Once"))
        h.reply("every", [.int(0)])
        XCTAssertEqual(h.runtime.value(of: "everyMinutes"), .int(0))
        XCTAssertEqual(h.texts("next_run").first, "Runs At", "a one-off routine shows Runs At")

        try h.tap("next_run")
        XCTAssertEqual(h.calls.last, "pickDate 1800000000.5 60")
        h.reply("nextPicked", [.int(1_900_000_000)])
        XCTAssertEqual(h.texts("next_run").prefix(2), ["Runs At", "at 1900000000"])

        h.runtime.set("instructions", .string(" Sum up the news\n"))
        try h.tap("save")
        XCTAssertEqual(h.saves.count, 1)
        XCTAssertEqual(record(h.saves[0][1])?["display"], .string("Digest"))
        XCTAssertEqual(Array(h.saves[0].dropFirst(2)), [.string("Morning"), .string("Sum up the news"), .int(0), .int(1_900_000_000), .null])
        XCTAssertEqual(h.runtime.value(of: "saving"), .bool(true))
        XCTAssertEqual(h.texts("save").first, "Saving…")
        XCTAssertTrue(h.runtime.handle("submit", [.string("title")]))
        h.refresh()
        XCTAssertEqual(h.saves.count, 1, "nothing is sent twice while saving")

        h.reply("saved", [.record(["kind": .string("agent"), "message": .string("The assistant is offline")]), .null])
        XCTAssertEqual(h.runtime.value(of: "saving"), .bool(false))
        XCTAssertEqual(h.calls.last, "info The assistant is offline")
        XCTAssertTrue(h.results.isEmpty)

        try h.tap("save")
        let saved: Value = .record(["kind": .string("schedule"), "id": .int(4), "title": .string("Morning")])
        h.reply("saved", [.string(""), saved])
        XCTAssertEqual(h.results, [.record(["kind": .string("schedule"), "id": .int(4), "title": .string("Morning"), "display": .string("Morning")])])
    }

    func testWatchShowsTheWatchedChatAndNoNextRun() throws {
        var state = schedule(every: 15, next: 0)
        state["routine"] = .record(["kind": .string("watch"), "id": .int(5), "title": .string("News"), "display": .string("Watch News")])
        let h = try Harness(state: state)
        XCTAssertEqual(h.texts("repeat"), ["Check", "Every 15 minutes"])
        XCTAssertNil(h.find("next_run"))
        var all: [String] = []
        func visit(_ e: Element) { if !e.style.text.isEmpty { all.append(e.style.text) }; e.children.forEach(visit) }
        visit(h.runtime.root)
        XCTAssertTrue(all.contains("Watches News for new messages."), "\(all)")
        XCTAssertTrue(all.contains("CHECKS"))
    }

    func testHookChatsAddRemoveEveryChatAndDelete() throws {
        let routine: Value = .record(["kind": .string("hook"), "id": .int(9), "title": .string("Translate"), "display": .string("Translate"), "chats": .list([.int(101)])])
        let chats: Value = .list([.record(["id": .int(101), "title": .string("Work")]), .record(["id": .int(102), "title": .string("")])])
        let h = try Harness(state: ["routine": routine, "name": .string("Translate"), "instructions": .string("Reply in English"), "allChats": .bool(false), "chats": chats])
        XCTAssertNil(h.find("repeat"))
        XCTAssertEqual(h.texts("chat.101"), ["Work"])
        XCTAssertEqual(h.texts("chat.102"), ["Chat 102"], "a chat without a known title shows its id")

        try h.menu("chat.101")
        XCTAssertEqual(h.menus.last, .list([.record(["title": .string("Remove"), "id": .int(0), "destructive": .bool(true), "icon": .string("menu_delete")])]))
        h.reply("chatMenu", [.int(0)])
        XCTAssertNil(h.find("chat.101"))
        try h.menu("chat.102")
        h.reply("chatMenu", [.int(0)])
        XCTAssertEqual(h.runtime.value(of: "chats"), .list([]))

        try h.tap("save")
        XCTAssertEqual(h.calls, ["info Choose Every Chat or add at least one chat."])
        XCTAssertTrue(h.saves.isEmpty)

        try h.tap("add_chat")
        h.reply("chatPicked", [.record(["id": .int(103), "title": .string("Family")])])
        h.reply("chatPicked", [.record(["id": .int(103), "title": .string("Family")])])
        XCTAssertEqual(h.runtime.value(of: "chats"), .list([.record(["id": .int(103), "title": .string("Family")])]), "a chat is added once")
        XCTAssertEqual(h.runtime.value(of: "allChats"), .bool(false))
        try h.tap("save")
        XCTAssertEqual(h.saves.last?.last, .list([.record(["id": .int(103), "title": .string("Family")])]))
        h.reply("saved", [.string("busy"), .null])

        try h.tap("all_chats")
        XCTAssertEqual(h.runtime.value(of: "allChats"), .bool(true))
        XCTAssertNil(h.find("chat.103"))
        try h.tap("save")
        XCTAssertEqual(h.saves.last?.last, .null, "every chat is sent as nil")
        h.reply("saved", [.string("busy"), .null])

        h.reset()
        try h.tap("delete")
        XCTAssertEqual(h.calls, ["confirm Delete Hook | \"Translate\" will stop running. | Delete"])
        XCTAssertTrue(h.results.isEmpty, "nothing closes before the confirmation")
        h.reply("deleteConfirmed", [])
        XCTAssertEqual(h.results, [.string("delete")])
    }

    func testLegacyEntriesOrderAndRawL10nKeysAcrossVariants() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("AIAssistantUI/Sources/AIAssistantUI/Loom/ai.routine.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implement("format.dateTime") { args in .string("at \(args[0].asInt ?? -1)") }
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: aiAssistantLoomModules).encoded())
        XCTAssertEqual(doc.title, "AIRoutine.EditorController.Routine")
        XCTAssertEqual(doc.meta["priority"], .string("medium"))

        func make(_ state: [String: Value]) -> LoomRuntime {
            let runtime = LoomRuntime(document: doc, environment: DefaultEnvironment(strings: [:]), initialState: state, libraries: libraries, trust: .app)
            _ = runtime.flush()
            return runtime
        }
        func ids(_ runtime: LoomRuntime) -> [String] {
            var out: [String] = []
            runtime.root.forEachDescendant { if !$0.style.id.isEmpty { out.append($0.style.id) } }
            return out
        }
        func texts(_ runtime: LoomRuntime) -> [String] {
            var out: [String] = []
            runtime.root.forEachDescendant { if $0.kind == .text { out.append($0.style.text) } }
            return out
        }
        func find(_ runtime: LoomRuntime, _ id: String) -> Element? {
            var found: Element?
            runtime.root.forEachDescendant { if found == nil && $0.style.id == id { found = $0 } }
            return found
        }

        let scheduled = make([
            "routine": .record(["kind": .string("schedule"), "id": .int(1), "title": .string("Morning Digest"), "display": .string("Morning Digest")]),
            "name": .string("Morning Digest"),
            "instructions": .string("Summarize unread"),
            "everyMinutes": .int(1440),
            "nextRun": .double(1_800_000_000),
            "saving": .bool(false),
        ])
        XCTAssertEqual(ids(scheduled), ["title", "instructions", "repeat", "next_run", "save", "delete"])
        XCTAssertEqual(texts(scheduled), [
            "AIRoutine.EditorController.Title",
            "AIRoutine.EditorController.Prompt",
            "AIRoutine.EditorController.Schedule",
            "AIRoutine.EditorController.Repeat",
            "AIRoutine.EditorController.EveryDay",
            "AIRoutine.EditorController.NextRun",
            "at 1800000000",
            "AIRoutine.EditorController.Save",
            "AIRoutine.EditorController.DeleteRoutine",
        ])
        XCTAssertEqual(find(scheduled, "title")?.style.placeholder, "AIRoutine.EditorController.RoutineName")
        XCTAssertEqual(find(scheduled, "instructions")?.style.placeholder, "AIRoutine.EditorController.InstructionsPlaceholder")

        let once = make([
            "routine": .record(["kind": .string("schedule"), "id": .int(1), "title": .string("Morning Digest"), "display": .string("Morning Digest")]),
            "name": .string("Morning Digest"),
            "instructions": .string("Summarize unread"),
            "everyMinutes": .int(0),
            "nextRun": .double(0),
            "saving": .bool(true),
        ])
        XCTAssertEqual(texts(once), [
            "AIRoutine.EditorController.Title",
            "AIRoutine.EditorController.Prompt",
            "AIRoutine.EditorController.Schedule",
            "AIRoutine.EditorController.Repeat",
            "AIRoutine.EditorController.Once",
            "AIRoutine.EditorController.RunsAt",
            "AIRoutine.EditorController.NotSet",
            "AIRoutine.EditorController.Saving",
            "AIRoutine.EditorController.DeleteRoutine",
        ])
        XCTAssertEqual(find(once, "save")?.style.disabled, true)
        var spinners = 0
        once.root.forEachDescendant { if $0.kind == .spinner { spinners += 1 } }
        XCTAssertEqual(spinners, 1)

        let watch = make([
            "routine": .record(["kind": .string("watch"), "id": .int(2), "title": .string("News"), "display": .string("News")]),
            "name": .string("News"),
            "instructions": .string("Summarize"),
            "everyMinutes": .int(15),
            "nextRun": .double(0),
            "saving": .bool(false),
        ])
        XCTAssertEqual(ids(watch), ["title", "instructions", "repeat", "save", "delete"])
        XCTAssertEqual(texts(watch), [
            "AIRoutine.EditorController.Title",
            "AIRoutine.EditorController.Prompt",
            "AIRoutine.EditorController.Checks",
            "AIRoutine.EditorController.Check",
            "AIRoutine.EditorController.EveryMinutes_other",
            "AIRoutine.EditorController.WatchesForNewMessages",
            "AIRoutine.EditorController.Save",
            "AIRoutine.EditorController.DeleteRoutine",
        ])

        let hook = make([
            "routine": .record(["kind": .string("hook"), "id": .int(3), "title": .string("Translate replies"), "display": .string("Translate replies")]),
            "name": .string("Translate replies"),
            "instructions": .string("Translate"),
            "allChats": .bool(false),
            "chats": .list([.record(["id": .int(101), "title": .string("Work Group")]), .record(["id": .int(102), "title": .string("Family")])]),
            "saving": .bool(false),
        ])
        XCTAssertEqual(ids(hook), ["title", "instructions", "all_chats", "chat.101", "chat.102", "add_chat", "save", "delete"])
        XCTAssertEqual(texts(hook), [
            "AIRoutine.EditorController.Title",
            "AIRoutine.EditorController.Instructions",
            "AIRoutine.EditorController.Chats",
            "AIRoutine.EditorController.EveryChat",
            "Work Group",
            "Family",
            "AIRoutine.EditorController.AddChat",
            "AIRoutine.EditorController.RemoveChatHelp",
            "AIRoutine.EditorController.Save",
            "AIRoutine.EditorController.DeleteHook",
        ])
        var hookCheck: Element?
        try XCTUnwrap(find(hook, "all_chats")).forEachDescendant { if $0.kind == .image && $0.style.image == "check" { hookCheck = $0 } }
        XCTAssertEqual(hookCheck?.style.hidden, true)

        let hookAll = make([
            "routine": .record(["kind": .string("hook"), "id": .int(3), "title": .string("Translate replies"), "display": .string("Translate replies")]),
            "name": .string("Translate replies"),
            "instructions": .string("Translate"),
            "allChats": .bool(true),
            "chats": .list([]),
            "saving": .bool(false),
        ])
        XCTAssertEqual(ids(hookAll), ["title", "instructions", "all_chats", "add_chat", "save", "delete"])
        var allCheck: Element?
        try XCTUnwrap(find(hookAll, "all_chats")).forEachDescendant { if $0.kind == .image && $0.style.image == "check" { allCheck = $0 } }
        XCTAssertEqual(allCheck?.style.hidden, false)
    }
}
