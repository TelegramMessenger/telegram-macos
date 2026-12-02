import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

final class BusinessQuickReplyFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "the account's quick reply shortcuts; Add a quick reply until the limit; a click opens the shortcut's messages",
        "Edit toggles selection mode (Done); removing selected shortcuts asks for confirmation",
        "reordering moves the list and saves the order",
        "the context menu edits a shortcut's name",
        "the name prompt filters the characters, rejects an empty name and duplicates; a rename keeps its own name",
    ]

    private func source(_ name: String) throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("BusinessUI/Sources/BusinessUI/Loom/\(name).loom"), encoding: .utf8)
    }

    private func find(_ runtime: LoomRuntime, _ match: (Element) -> Bool) -> [Element] {
        var found: [Element] = []
        func visit(_ e: Element) { if match(e) { found.append(e) }; e.children.forEach(visit) }
        visit(runtime.root)
        return found
    }

    private func reply(_ id: String, more: Int = 0) -> Value {
        .record(["id": .string(id), "spans": .list([.record(["text": .string("/\(id) "), "color": .string("text")]), .record(["text": .string("Hello")])]), "more": .int(more)])
    }

    private let strings = [
        "Business.QuickReply.More1_other": "+%d MORE",
        "Business.QuickReply.ConfirmDelete": "Delete?",
        "Business.QuickReply.EditName": "Edit Name",
        "Business.QuickReply.Add.Error": "Exists",
    ]

    private func list(items: [Value], limit: Int = 18, _ calls: @escaping (String) -> Void) throws -> LoomRuntime {
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("quickReplies.list") { _, _, update in
            update(.record(["ready": .bool(true), "limit": .int(limit), "avatar": .string("peer:1"), "items": .list(items)]))
            return {}
        }
        for name in ["open", "add", "editName", "remove", "reorder"] {
            libraries.implementAction("quickReplies." + name) { args, _ in
                calls(name + ":" + args.map { $0.asList.map { $0.map(\.text).joined(separator: "|") } ?? $0.text }.joined(separator: ","))
            }
        }
        libraries.implementAction("ui.menu") { args, _ in calls("menu:" + args[0].text) }
        libraries.implementAction("ui.confirm") { args, _ in calls("confirm:" + args[0].text + ":" + args[2].text) }
        let source = try source("business.quickreplies")
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.title, "Business.QuickReply.Title")
        XCTAssertEqual(doc.meta["analytics"]?.asString, "settings.business.quick_replies")
        XCTAssertEqual(doc.meta["done"]?.asString, "Navigation.Edit")
        let runtime = LoomRuntime(document: doc, environment: DefaultEnvironment(strings: strings), libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let e = try XCTUnwrap(find(runtime) { $0.style.id == id && $0.style.onTap != nil }.first, id)
        runtime.perform(action: try XCTUnwrap(e.style.onTap), on: e)
        _ = runtime.flush()
    }

    private func texts(_ runtime: LoomRuntime) -> [String] {
        find(runtime) { $0.kind == .text }.map { $0.style.text }
    }

    func testAddRowUntilTheLimitAndRowsOpen() throws {
        var calls: [String] = []
        let runtime = try list(items: [reply("hi", more: 2), reply("bye")]) { calls.append($0) }
        XCTAssertTrue(texts(runtime).contains("+2 MORE"))
        XCTAssertEqual(texts(runtime).filter { $0.hasSuffix("MORE") }.count, 1)
        try tap(runtime, "add")
        try tap(runtime, "hi")
        XCTAssertEqual(calls, ["add:", "open:hi"])

        let full = try list(items: [reply("a"), reply("b")], limit: 2) { _ in }
        XCTAssertTrue(find(full) { $0.style.id == "add" }.isEmpty)
    }

    func testEditingTogglesDoneAndRemovesWithConfirmation() throws {
        var calls: [String] = []
        let runtime = try list(items: [reply("hi"), reply("bye")]) { calls.append($0) }
        XCTAssertTrue(runtime.handle("done"))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "editing"), .bool(true))
        XCTAssertEqual(runtime.value(of: "bar"), .record(["title": .string("Navigation.Done"), "enabled": .bool(true)]))
        try tap(runtime, "hi")
        XCTAssertEqual(calls, [])
        XCTAssertTrue(runtime.handle("remove", [.string("bye")]))
        XCTAssertTrue(runtime.handle("removeConfirmed"))
        XCTAssertEqual(calls, ["confirm:removeConfirmed:Delete?", "remove:bye"])
        XCTAssertTrue(runtime.handle("done"))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "bar"), .record(["title": .string("Navigation.Edit"), "enabled": .bool(true)]))
    }

    func testReorderMovesTheListAndSavesNames() throws {
        var calls: [String] = []
        let runtime = try list(items: [reply("a"), reply("b"), reply("c")]) { calls.append($0) }
        XCTAssertTrue(find(runtime) { $0.style.onMove != nil }.isEmpty)
        XCTAssertTrue(runtime.handle("done"))
        _ = runtime.flush()
        let loops = find(runtime) { $0.kind == .forEach && $0.style.onMove != nil }
        XCTAssertEqual(loops.count, 1)
        let loop = try XCTUnwrap(loops.first)
        XCTAssertFalse(loop.isLazy)
        XCTAssertEqual(loop.children.count, 3)
        runtime.perform(action: try XCTUnwrap(loop.style.onMove), on: loop, arguments: [0, 2])
        _ = runtime.flush()
        XCTAssertEqual(calls, ["reorder:b|c|a"])
        calls.removeAll()
        XCTAssertTrue(runtime.handle("done"))
        _ = runtime.flush()
        XCTAssertTrue(runtime.handle("reordered", [.int(2), .int(0)]))
        calls.removeAll()
        XCTAssertTrue(runtime.handle("reordered", [.int(0), .int(2)]))
        XCTAssertTrue(runtime.handle("reordered", [.int(2), .int(1)]))
        XCTAssertTrue(runtime.handle("reordered", [.int(1), .int(1)]))
        XCTAssertEqual(calls, ["reorder:b|c|a", "reorder:b|a|c"])
    }

    func testMenuEditsTheName() throws {
        var calls: [String] = []
        let runtime = try list(items: [reply("hi")]) { calls.append($0) }
        XCTAssertTrue(runtime.handle("menu", [.string("hi")]))
        XCTAssertTrue(runtime.handle("menu", [.string("add")]))
        XCTAssertTrue(runtime.handle("rowAction", [.list([.string("editName"), .string("hi")])]))
        XCTAssertEqual(calls, ["menu:rowAction", "editName:hi"])
    }

    func testQuickRepliesLegacyEntriesIconsAndOrder() throws {
        func ids(_ runtime: LoomRuntime) -> [String] {
            find(runtime) { !$0.style.id.isEmpty }.map { $0.style.id }
        }
        func images(_ runtime: LoomRuntime) -> [String] {
            find(runtime) { $0.kind == .image }.map { $0.style.image }
        }
        func mediaAndTexts(_ runtime: LoomRuntime) -> [String] {
            find(runtime) { $0.kind == .media || $0.kind == .text }.map { $0.kind == .media ? "media:\($0.style.image)" : "text:\($0.style.text)" }
        }

        let runtime = try list(items: [reply("hello"), reply("prices", more: 2), reply("thanks")]) { _ in }
        XCTAssertEqual(ids(runtime), ["add", "hello", "prices", "thanks"])
        XCTAssertEqual(mediaAndTexts(runtime), [
            "media:lottie:business_quick_reply",
            "text:Business.QuickReply.Header",
            "text:Business.QuickReply.Add",
            "text:/hello Hello",
            "text:/prices Hello",
            "text:+2 MORE",
            "text:/thanks Hello",
        ])
        XCTAssertEqual(images(runtime), ["icon.stickersAddFeatured", "peer:1", "peer:1", "peer:1"])
        XCTAssertEqual(find(runtime) { $0.kind == .divider }.count, 3)

        XCTAssertTrue(runtime.handle("done"))
        _ = runtime.flush()
        XCTAssertEqual(ids(runtime), ["add", "hello", "prices", "thanks"])
        XCTAssertEqual(images(runtime), [
            "icon.stickersAddFeatured",
            "peer:1", "icon.deleteItem", "icon.resort",
            "peer:1", "icon.deleteItem", "icon.resort",
            "peer:1", "icon.deleteItem", "icon.resort",
        ])

        let empty = try list(items: []) { _ in }
        XCTAssertEqual(ids(empty), ["add"])
        XCTAssertEqual(mediaAndTexts(empty), [
            "media:lottie:business_quick_reply",
            "text:Business.QuickReply.Header",
            "text:Business.QuickReply.Add",
        ])
        XCTAssertEqual(images(empty), ["icon.stickersAddFeatured"])
        XCTAssertEqual(find(empty) { $0.kind == .divider }.count, 0)

        let fullItems = (0 ..< 18).map { reply("reply\($0)") }
        let full = try list(items: fullItems, limit: 18) { _ in }
        XCTAssertEqual(ids(full), (0 ..< 18).map { "reply\($0)" })
        XCTAssertEqual(texts(full), ["Business.QuickReply.Header"] + (0 ..< 18).map { "/reply\($0) Hello" })
        XCTAssertEqual(find(full) { $0.kind == .divider }.count, 17)
    }

    private func name(initial: String, names: [String], environmentStrings: [String: String]? = nil, _ calls: @escaping (String) -> Void) throws -> LoomRuntime {
        let libraries = LoomTelegramLibraries.registry()
        libraries.implement("quickReplies.cleanName") { args in
            .string((args.first?.text ?? "").trimmingCharacters(in: CharacterSet.alphanumerics.inverted))
        }
        libraries.implementAction("ui.shake") { args, _ in calls("shake:" + args[0].text) }
        libraries.implementAction("ui.done") { args, _ in calls("done:" + (args.first?.text ?? "")) }
        let source = try source("business.quickreplyname")
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.meta["presentation"]?.asString, "modal")
        XCTAssertEqual(doc.meta["button"]?.asString, "Modal.Done")
        XCTAssertEqual(doc.meta["closeButton"], .bool(true))
        XCTAssertEqual(doc.meta["returnKey"]?.asString, "primary")
        XCTAssertEqual(doc.meta["analytics"]?.asString, "settings.business.quick_replies.name")
        let runtime = LoomRuntime(document: doc, environment: DefaultEnvironment(strings: environmentStrings ?? strings), libraries: libraries, trust: .app)
        runtime.set("name", .string(initial))
        runtime.set("initial", .string(initial))
        runtime.set("names", .list(names.map { .string($0) }))
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    func testNameFiltersAndRejectsEmptyAndDuplicates() throws {
        var calls: [String] = []
        let runtime = try name(initial: "", names: ["hi"]) { calls.append($0) }
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls, ["shake:name"])
        XCTAssertTrue(runtime.handle("input", [.string("name"), .string("/hi!")]))
        XCTAssertEqual(runtime.value(of: "name"), .string("hi"))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(runtime.value(of: "error"), .string("Exists"))
        XCTAssertEqual(calls, ["shake:name", "shake:name"])
        XCTAssertTrue(runtime.handle("input", [.string("name"), .string("hi there")]))
        XCTAssertEqual(runtime.value(of: "error"), .string(""))
        XCTAssertTrue(runtime.handle("submit", [.string("name")]))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls, ["shake:name", "shake:name", "done:hi there"])
    }

    func testRenameKeepsItsOwnName() throws {
        var calls: [String] = []
        let runtime = try name(initial: "hi", names: ["hi", "bye"]) { calls.append($0) }
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls, ["done:hi"])
    }

    func testNameModalMatchesLegacyKeysLimitAndOrder() throws {
        let addRuntime = try name(initial: "", names: ["hello", "prices"], environmentStrings: [:]) { _ in }
        let addItems = find(addRuntime) { $0.kind == .text || $0.kind == .textField }
        XCTAssertEqual(addItems.map(\.kind), [.text, .textField])
        XCTAssertEqual(addItems[0].style.text, "Business.QuickReply.Add.Info")
        XCTAssertEqual(addItems[1].style.id, "name")
        XCTAssertFalse(addItems[1].style.secure)
        XCTAssertEqual(addItems[1].style.placeholder, "Business.QuickReply.Add.Placeholder")
        XCTAssertEqual(addItems[1].style.limit, 40)

        XCTAssertTrue(addRuntime.handle("input", [.string("name"), .string("hello")]))
        XCTAssertTrue(addRuntime.handle("primary"))
        _ = addRuntime.flush()
        let errorItems = find(addRuntime) { $0.kind == .text || $0.kind == .textField }
        XCTAssertEqual(errorItems.map(\.kind), [.text, .textField, .text])
        XCTAssertEqual(errorItems[0].style.text, "Business.QuickReply.Add.Info")
        XCTAssertEqual(errorItems[2].style.text, "Business.QuickReply.Add.Error")

        let editRuntime = try name(initial: "prices", names: ["hello", "prices"], environmentStrings: [:]) { _ in }
        let editItems = find(editRuntime) { $0.kind == .text || $0.kind == .textField }
        XCTAssertEqual(editItems.map(\.kind), [.text, .textField])
        XCTAssertEqual(editItems[0].style.text, "Business.QuickReply.Edit.Info")
        XCTAssertEqual(editItems[1].style.placeholder, "Business.QuickReply.Add.Placeholder")
        XCTAssertEqual(editItems[1].style.limit, 40)
    }
}
