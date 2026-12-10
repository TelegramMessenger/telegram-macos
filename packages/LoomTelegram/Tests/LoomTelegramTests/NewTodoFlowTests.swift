import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class NewTodoFlowTests: XCTestCase {
    private final class Calls {
        var actions: [String] = []
        var filters: [String] = []
        var savedDraft: Value?
        var replacement: Value?
        var rewriteReply: ((Value) -> Void)?
        var waitForRewrite = false
    }

    private func record(_ value: Value?) -> LoomRecord {
        guard case let .record(fields)? = value else { return LoomRecord() }
        return fields
    }

    private func task(_ id: Int, text: String = "") -> Value {
        .record(["text": .string(text), "entities": .list([]), "taskId": .int(id)])
    }

    private func screen(
        _ calls: Calls,
        mode: String = "create",
        title: String? = nil,
        tasks: [Value] = [],
        focusedTaskId: Value = .null,
        taskLimit: Int = 3
    ) throws -> LoomRuntime {
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("newTodo.initialData") { _, _, update in
            update(.record([
                "ready": .bool(true), "mode": .string(mode), "title": title.map(Value.string) ?? .null, "titleEntities": .list([]),
                "tasks": .list(tasks), "titleLimit": .int(8), "taskTextLimit": .int(12), "taskLimit": .int(taskLimit),
                "othersCanComplete": mode == "create" ? .null : .bool(true), "othersCanAdd": mode == "create" ? .null : .bool(true),
                "premium": .bool(true), "focusedTaskId": focusedTaskId
            ]))
            return {}
        }
        libraries.implement("newPoll.filterText") { args in
            let kind = args[0].text
            let raw = args[1].text
            calls.filters.append("\(kind):\(raw)")
            let trimmed = raw.trimmingCharacters(in: .newlines)
            return .record(["text": .string(trimmed), "entities": args[2]])
        }
        libraries.implementAction("newTodo.rewrite") { args, call in
            calls.actions.append("rewrite")
            if calls.waitForRewrite {
                calls.rewriteReply = { call.send(args[0].text, [$0]) }
            } else {
                call.send(args[0].text, [.null])
            }
        }
        libraries.implementAction("newTodo.cancelRewrite") { _, _ in
            calls.actions.append("cancel")
            calls.rewriteReply = nil
        }
        libraries.implementAction("newTodo.save") { args, call in
            calls.actions.append("save")
            calls.savedDraft = args[1]
            calls.replacement = args[2]
            call.send(args[0].text, [])
        }
        libraries.implement("newTodo.pasteTasks") { args in
            let lines = args[0].text.components(separatedBy: .newlines).prefix(max(0, args[1].asInt ?? 0)).map {
                String($0.trimmingCharacters(in: .whitespacesAndNewlines).prefix(max(0, args[2].asInt ?? 0)))
            }.filter { !$0.isEmpty }
            calls.actions.append("pasteTasks:\(args[1].asInt ?? 0)")
            return .list(lines.map(Value.string))
        }
        for name in ["reveal", "focus", "shake", "done", "pass"] {
            libraries.implementAction("ui.\(name)") { args, _ in
                calls.actions.append(args.first.map { "\(name):\($0.text)" } ?? name)
            }
        }

        var root = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 4 { root.deleteLastPathComponent() }
        let file = root.appendingPathComponent("PollResultsUI/Sources/PollResultsUI/Loom/poll.newtodo.loom")
        let source = try String(contentsOf: file, encoding: .utf8)
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
        XCTAssertEqual(document.meta["presentation"], .string("modal"))
        XCTAssertEqual(document.meta["buttonState"], .string("button"))
        XCTAssertEqual(document.meta["analytics"], .string("chat.checklist_create"))
        let runtime = LoomRuntime(document: document, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func element(_ runtime: LoomRuntime, _ id: String) -> Element? {
        _ = runtime.flush()
        func find(_ element: Element) -> Element? {
            if element.style.id == id { return element }
            return element.children.lazy.compactMap(find).first
        }
        return find(runtime.root)
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let row = try XCTUnwrap(element(runtime, id), id)
        runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
        _ = runtime.flush()
    }

    private func edit(_ runtime: LoomRuntime, _ id: String, _ text: String, entities: [Value] = []) throws {
        let field = try XCTUnwrap(element(runtime, id), id)
        let value: Value = .record(["text": .string(text), "entities": .list(entities)])
        if field.style.binding != nil {
            runtime.writeBinding(field, .string(text), newValue: value)
        } else {
            runtime.perform(action: try XCTUnwrap(field.style.onChange), on: field, arguments: [value])
        }
        _ = runtime.flush()
    }

    private func deliverReplies() {
        let delivered = expectation(description: "Checklist action replies delivered")
        DispatchQueue.main.async {
            DispatchQueue.main.async { delivered.fulfill() }
        }
        wait(for: [delivered], timeout: 1)
    }

    private func taskIds(_ runtime: LoomRuntime) -> [String] {
        (runtime.value(of: "tasks")?.asList ?? []).map { record($0)["id"]?.text ?? "" }
    }

    private func texts(_ runtime: LoomRuntime) -> [String] {
        (runtime.value(of: "tasks")?.asList ?? []).map { record($0)["text"]?.text ?? "" }
    }

    private func key(_ runtime: LoomRuntime, _ name: String, _ id: String, send: Bool = false) {
        XCTAssertTrue(runtime.handle("fieldKey", [.string(name), .string(id), .bool(send)]))
        _ = runtime.flush()
    }

    private func paste(_ runtime: LoomRuntime, _ id: String, _ text: String) {
        XCTAssertTrue(runtime.handle("paste", [.string(id), .string(text)]))
        _ = runtime.flush()
    }

    private func enabled(_ runtime: LoomRuntime) -> Bool {
        record(runtime.value(of: "button"))["enabled"]?.isTruthy == true
    }

    func testCreateAddsAndRemovesTasksWithoutResettingPermissions() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        XCTAssertEqual(taskIds(runtime), ["task.1"])
        XCTAssertFalse(enabled(runtime))
        try tap(runtime, "othersCanAdd")
        try tap(runtime, "othersCanComplete")
        XCTAssertNil(element(runtime, "othersCanAdd"))

        try tap(runtime, "addTask")
        try tap(runtime, "addTask")
        XCTAssertEqual(taskIds(runtime), ["task.1", "task.2", "task.3"])
        XCTAssertNil(element(runtime, "addTask"))
        try tap(runtime, "remove.task.2")
        try tap(runtime, "addTask")

        XCTAssertEqual(taskIds(runtime), ["task.1", "task.3", "task.4"])
        XCTAssertEqual(calls.actions, ["reveal:task.2", "focus:task.2", "reveal:task.3", "focus:task.3", "focus:task.1", "reveal:task.4", "focus:task.4"])
        XCTAssertEqual(runtime.value(of: "othersCanComplete"), .bool(false))
        try tap(runtime, "othersCanComplete")
        XCTAssertEqual(runtime.value(of: "othersCanAdd"), .bool(false))
    }

    func testReturnValidatesAndCreateSavesRichText() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        try tap(runtime, "title")
        XCTAssertEqual(calls.actions, ["shake:title", "shake:task.1", "reveal:title", "focus:title"])
        XCTAssertFalse(enabled(runtime))

        try edit(runtime, "title", "\nPacking")
        try edit(runtime, "task.1", "🧳🧳🧳🧳🧳🧳🧳")
        XCTAssertFalse(enabled(runtime))
        let emoji: Value = .record(["type": .string("customEmoji"), "text": .string("🧳"), "offset": .int(0), "length": .int(2), "fileId": .string("100")])
        try edit(runtime, "task.1", "🧳", entities: [emoji])
        XCTAssertTrue(enabled(runtime))
        try tap(runtime, "task.1")
        deliverReplies()
        XCTAssertEqual(Array(calls.actions.suffix(3)), ["rewrite", "save", "done"])
        XCTAssertEqual(calls.filters, ["question:\nPacking", "task:🧳🧳🧳🧳🧳🧳🧳", "task:🧳"])
        let draft = record(calls.savedDraft)
        XCTAssertEqual(draft["title"], .string("Packing"))
        XCTAssertEqual(record(draft["tasks"]?.asList?.first)["entities"], .list([emoji]))
    }

    func testEditFocusesRequestedTaskAndKeepsItsServerId() throws {
        let calls = Calls()
        let runtime = try screen(calls, mode: "edit", title: "Packing", tasks: [task(33, text: "Passport")], focusedTaskId: .int(33))
        XCTAssertEqual(runtime.value(of: "titleKey"), .string("NewTodo.Title.Edit"))
        XCTAssertEqual(record(runtime.value(of: "button"))["title"], .string("NewTodo.Action.Edit"))
        XCTAssertTrue(enabled(runtime))
        XCTAssertTrue(runtime.handle("appear"))
        try edit(runtime, "task.1", "Tickets")
        XCTAssertTrue(runtime.handle("primary"))
        deliverReplies()

        XCTAssertEqual(calls.actions, ["reveal:task.1", "focus:task.1", "save", "done"])
        let savedTask = record(record(calls.savedDraft)["tasks"]?.asList?.first)
        XCTAssertEqual(savedTask["taskId"], .int(33))
        XCTAssertEqual(savedTask["text"], .string("Tickets"))
    }

    func testAppendKeepsOriginalTasksReadOnlyAndHonorsLimit() throws {
        let calls = Calls()
        let runtime = try screen(calls, mode: "append", title: "Packing", tasks: [task(7, text: "Passport")], taskLimit: 2)
        XCTAssertEqual(runtime.value(of: "titleKey"), .string("NewTodo.Title.AddTask"))
        XCTAssertEqual(record(runtime.value(of: "button"))["title"], .string("NewTodo.Action.Add"))
        XCTAssertEqual(element(runtime, "title")?.style.disabled, true)
        XCTAssertEqual(element(runtime, "task.1")?.style.disabled, true)
        XCTAssertNil(element(runtime, "othersCanComplete"))
        XCTAssertNil(element(runtime, "remove.task.1"))
        XCTAssertNil(element(runtime, "addTask"))
        XCTAssertFalse(enabled(runtime))
        XCTAssertTrue(runtime.handle("appear"))
        try edit(runtime, "task.2", "Tickets")
        XCTAssertTrue(runtime.handle("primary"))
        deliverReplies()

        XCTAssertEqual(calls.actions, ["reveal:task.2", "focus:task.2", "save", "done"])
        let saved = try XCTUnwrap(record(calls.savedDraft)["tasks"]?.asList)
        XCTAssertEqual(saved.first, .record(["id": "task.1", "text": "Passport", "entities": .list([]), "enabled": false, "taskId": 7]))
        XCTAssertEqual(record(saved.last)["text"], .string("Tickets"))
        XCTAssertEqual(record(saved.last)["enabled"], .bool(true))
    }

    func testChangedDraftIgnoresStaleRewriteAndSecondSendCancelsPendingRewrite() throws {
        let calls = Calls()
        calls.waitForRewrite = true
        let runtime = try screen(calls, title: "Packing")
        try edit(runtime, "task.1", "Passport")
        XCTAssertTrue(runtime.handle("primary"))
        try edit(runtime, "task.1", "Tickets")
        let rewritten: Value = .record(["title": .string("Travel"), "tasks": .list([.string("Documents")])])
        calls.rewriteReply?(rewritten)
        deliverReplies()
        XCTAssertNil(calls.savedDraft)
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertTrue(runtime.handle("primary"))
        deliverReplies()
        XCTAssertEqual(calls.actions, ["rewrite", "rewrite", "cancel", "save", "done"])
        XCTAssertEqual(calls.replacement, .null)
        XCTAssertEqual(record(record(calls.savedDraft)["tasks"]?.asList?.first)["text"], .string("Tickets"))
    }

    func testAcceptedRewriteSavesWithCurrentFlagsAndClosingCancels() throws {
        let calls = Calls()
        calls.waitForRewrite = true
        let runtime = try screen(calls, title: "Packing")
        try edit(runtime, "task.1", "Passport")
        XCTAssertTrue(runtime.handle("primary"))
        try tap(runtime, "othersCanAdd")
        let replacement: Value = .record(["title": .string("Travel"), "tasks": .list([.string("Documents")])])
        calls.rewriteReply?(replacement)
        deliverReplies()
        XCTAssertEqual(calls.actions, ["rewrite", "save", "done"])
        XCTAssertEqual(calls.replacement, replacement)
        XCTAssertEqual(record(calls.savedDraft)["othersCanAdd"], .bool(false))

        let closeCalls = Calls()
        closeCalls.waitForRewrite = true
        let closing = try screen(closeCalls, title: "Packing")
        try edit(closing, "task.1", "Passport")
        XCTAssertTrue(closing.handle("primary"))
        XCTAssertTrue(closing.handle("close"))
        XCTAssertEqual(closeCalls.actions, ["rewrite", "cancel", "done"])
        XCTAssertNil(closeCalls.rewriteReply)
    }

    func testBackspaceInAnEmptyTaskDeletesItAndFocusesTheOneBefore() throws {
        let calls = Calls()
        let runtime = try screen(calls, mode: "edit", title: "Packing", tasks: [task(1, text: "Passport"), task(2), task(3)], taskLimit: 5)
        key(runtime, "delete", "task.2")
        XCTAssertEqual(taskIds(runtime), ["task.1", "task.3"])
        XCTAssertEqual(calls.actions, ["focus:task.1"])
        key(runtime, "delete", "task.1")
        key(runtime, "delete", "title")
        key(runtime, "return", "task.3", send: true)
        XCTAssertEqual(taskIds(runtime), ["task.1", "task.3"])
        XCTAssertEqual(calls.actions, ["focus:task.1", "pass", "pass", "pass"])
        try edit(runtime, "task.3", "Tickets")
        try edit(runtime, "task.3", "")
        key(runtime, "delete", "task.3")
        key(runtime, "delete", "task.1")
        XCTAssertEqual(taskIds(runtime), ["task.1"])
        XCTAssertEqual(Array(calls.actions.suffix(2)), ["focus:task.1", "pass"])
    }

    func testReturnOffTheSendKeyAddsATaskOrMovesToTheNextField() throws {
        let calls = Calls()
        let runtime = try screen(calls, mode: "edit", title: "Packing", taskLimit: 2)
        key(runtime, "return", "title")
        XCTAssertEqual(taskIds(runtime), ["task.1"])
        key(runtime, "return", "title")
        key(runtime, "return", "task.1")
        XCTAssertEqual(taskIds(runtime), ["task.1", "task.2"])
        key(runtime, "return", "task.1")
        key(runtime, "return", "task.2")
        key(runtime, "return", "task.2", send: true)
        XCTAssertEqual(taskIds(runtime), ["task.1", "task.2"])
        XCTAssertEqual(calls.actions, ["reveal:task.1", "focus:task.1", "pass", "reveal:task.2", "focus:task.2", "focus:task.2", "pass"])
    }

    func testMultiLinePasteIntoTheEmptyLastTaskSplitsIntoTasks() throws {
        let calls = Calls()
        let runtime = try screen(calls, mode: "edit", title: "Packing", tasks: [task(1, text: "Passport"), task(2)], taskLimit: 4)
        paste(runtime, "task.1", "a\nb")
        paste(runtime, "title", "a\nb")
        paste(runtime, "task.2", " \n\n")
        XCTAssertEqual(calls.actions, ["pass", "pass", "pasteTasks:3", "pass"])
        calls.actions = []

        paste(runtime, "task.2", "  one \n\ntwo two two two two\nthree")
        XCTAssertEqual(calls.actions, ["pasteTasks:3"])
        XCTAssertEqual(taskIds(runtime), ["task.1", "task.2", "task.3"])
        XCTAssertEqual(texts(runtime), ["Passport", "one", "two two two "])
        XCTAssertTrue(enabled(runtime))
        paste(runtime, "task.3", "four")
        XCTAssertEqual(calls.actions.last, "pass")
        try tap(runtime, "addTask")
        paste(runtime, "task.4", "four\nfive")
        XCTAssertEqual(taskIds(runtime), ["task.1", "task.2", "task.3", "task.4"])
        XCTAssertEqual(texts(runtime).last, "four")
        XCTAssertNil(element(runtime, "addTask"))
    }
}
