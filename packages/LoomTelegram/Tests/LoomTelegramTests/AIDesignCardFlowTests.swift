// Behaviour of the design change card (ai.design.card) and its history list (ai.design.history), each asserted below:
// 1. After a change the card shows the request, "Version n of m", and enables Undo and History; Redo and Original follow canRedo and the version (states).
// 2. A tap emits action(undo|redo|original|history) once; undo, redo and original stay disabled until the host sends the next card state, history never locks (taps).
// 3. ⌘Z and ⇧⌘Z reach the card as keyUndo and keyRedo and do what the buttons do, only when allowed (keys).
// 4. At the original version Undo and Original are disabled and Redo is enabled (original).
// 5. The history lists the newest version first with the user's words, marks the current one, and a tap on another version finishes with its number (history).
import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class AIDesignCardFlowTests: XCTestCase {
    private final class Sink: LoomRuntimeDelegate {
        var events: [(name: String, args: [Value])] = []
        func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) { events.append((name, args)) }
        func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) {}
    }

    private func source(_ id: String) throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("AIAssistantUI/Sources/AIAssistantUI/Loom/\(id).loom"), encoding: .utf8)
    }

    private func card(version: Int, versions: Int, canUndo: Bool, canRedo: Bool, request: String = "make the title bigger", revision: Int = 0) -> Value {
        .record([
            "screen": .string("settings.appearance"), "title": .string("Appearance"), "request": .string(request), "summary": .string("Changed 1 line"),
            "version": .int(version), "versions": .int(versions), "canUndo": .bool(canUndo), "canRedo": .bool(canRedo), "error": .string(""), "revision": .int(revision),
        ])
    }

    private func runtime(_ id: String, state: [String: Value], libraries: LoomLibraries = LoomTelegramLibraries.registry()) throws -> (LoomRuntime, Sink) {
        let document = try Document(data: LoomCompiler.compile(try source(id), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let sink = Sink()
        let strings = [
            "AIAssistant.DesignCard.ChangedScreen": "%1$@ changed",
            "AIAssistant.DesignCard.Version": "Version %1$d of %2$d",
            "AIAssistant.DesignCard.Original": "Telegram's original look",
            "AIAssistant.DesignHistory.Version": "Version %1$d · %2$@",
        ]
        let runtime = LoomRuntime(document: document, environment: DefaultEnvironment(strings: strings), initialState: state, libraries: libraries, trust: .app)
        runtime.delegate = sink
        _ = runtime.flush()
        return (runtime, sink)
    }

    private func element(_ id: String, in runtime: LoomRuntime) throws -> Element {
        var match: Element?
        runtime.root.forEachDescendant { if $0.style.id == id { match = $0 } }
        return try XCTUnwrap(match, id)
    }

    private func texts(_ runtime: LoomRuntime) -> [String] {
        var out: [String] = []
        runtime.root.forEachDescendant { if $0.kind == .text { out.append($0.style.text) } }
        return out
    }

    private func enabled(_ id: String, in runtime: LoomRuntime) throws -> Bool {
        !(try element(id, in: runtime).style.disabled)
    }

    private func tap(_ id: String, in runtime: LoomRuntime) throws {
        let button = try element(id, in: runtime)
        guard !button.style.disabled else { return }
        runtime.perform(action: try XCTUnwrap(button.style.onTap, id), on: button)
        _ = runtime.flush()
    }

    private func actions(_ sink: Sink) -> [String] {
        sink.events.filter { $0.name == "action" }.compactMap { $0.args.first?.asString }
    }

    func testStates() throws {
        let (runtime, _) = try runtime("ai.design.card", state: ["card": card(version: 2, versions: 3, canUndo: true, canRedo: false)])
        XCTAssertEqual(try element("heading", in: runtime).style.text, "Appearance changed")
        XCTAssertEqual(try element("status", in: runtime).style.text, "Version 2 of 2")
        XCTAssertEqual(try element("change", in: runtime).style.text, "make the title bigger")
        XCTAssertTrue(try enabled("undo", in: runtime))
        XCTAssertFalse(try enabled("redo", in: runtime))
        XCTAssertTrue(try enabled("original", in: runtime))
        XCTAssertTrue(try enabled("history", in: runtime))

        runtime.set("card", card(version: 1, versions: 3, canUndo: true, canRedo: true, request: "", revision: 1))
        _ = runtime.flush()
        XCTAssertTrue(try enabled("redo", in: runtime))
        XCTAssertEqual(try element("change", in: runtime).style.text, "Changed 1 line")
    }

    func testTaps() throws {
        let (runtime, sink) = try runtime("ai.design.card", state: ["card": card(version: 2, versions: 3, canUndo: true, canRedo: true)])
        try tap("undo", in: runtime)
        XCTAssertEqual(actions(sink), ["undo"])
        XCTAssertFalse(try enabled("undo", in: runtime))
        XCTAssertFalse(try enabled("redo", in: runtime))
        XCTAssertFalse(try enabled("original", in: runtime))
        try tap("redo", in: runtime)
        try tap("original", in: runtime)
        XCTAssertEqual(actions(sink), ["undo"])
        try tap("history", in: runtime)
        XCTAssertEqual(actions(sink), ["undo", "history"])

        runtime.set("card", card(version: 1, versions: 3, canUndo: true, canRedo: true, revision: 1))
        _ = runtime.flush()
        XCTAssertTrue(try enabled("redo", in: runtime))
        try tap("redo", in: runtime)
        runtime.set("card", card(version: 2, versions: 3, canUndo: true, canRedo: false, revision: 2))
        _ = runtime.flush()
        try tap("original", in: runtime)
        XCTAssertEqual(actions(sink), ["undo", "history", "redo", "original"])
    }

    func testKeys() throws {
        let (runtime, sink) = try runtime("ai.design.card", state: ["card": card(version: 2, versions: 3, canUndo: true, canRedo: false)])
        XCTAssertTrue(runtime.handle("keyRedo"))
        _ = runtime.flush()
        XCTAssertEqual(actions(sink), [])
        XCTAssertTrue(runtime.handle("keyUndo"))
        _ = runtime.flush()
        XCTAssertTrue(runtime.handle("keyUndo"))
        _ = runtime.flush()
        XCTAssertEqual(actions(sink), ["undo"])
        runtime.set("card", card(version: 1, versions: 3, canUndo: true, canRedo: true, revision: 1))
        _ = runtime.flush()
        XCTAssertTrue(runtime.handle("keyRedo"))
        _ = runtime.flush()
        XCTAssertEqual(actions(sink), ["undo", "redo"])
    }

    func testOriginal() throws {
        let (runtime, sink) = try runtime("ai.design.card", state: ["card": card(version: 0, versions: 3, canUndo: false, canRedo: true)])
        XCTAssertEqual(try element("status", in: runtime).style.text, "Telegram's original look")
        XCTAssertFalse(try enabled("undo", in: runtime))
        XCTAssertFalse(try enabled("original", in: runtime))
        XCTAssertTrue(try enabled("redo", in: runtime))
        try tap("undo", in: runtime)
        try tap("original", in: runtime)
        XCTAssertEqual(actions(sink), [])
        try tap("redo", in: runtime)
        XCTAssertEqual(actions(sink), ["redo"])
    }

    func testHistory() throws {
        let libraries = LoomTelegramLibraries.registry()
        var done: [Value] = []
        libraries.implementAction("ui.done") { args, _ in done.append(contentsOf: args) }
        let versions: Value = .list([
            .record(["version": .int(0), "request": .string(""), "date": .int(1_764_800_000), "summary": .string("Original")]),
            .record(["version": .int(1), "request": .string("make the title bigger"), "date": .int(1_764_800_100), "summary": .string("Changed 1 line")]),
            .record(["version": .int(2), "request": .string("translate one"), "date": .int(1_764_800_200), "summary": .string("Changed 1 line")]),
        ])
        let (runtime, _) = try runtime("ai.design.history", state: ["history": .record(["title": .string("Appearance"), "current": .int(1), "versions": versions])], libraries: libraries)
        let titles = texts(runtime)
        let newest = try XCTUnwrap(titles.firstIndex(of: "translate one"))
        let older = try XCTUnwrap(titles.firstIndex(of: "make the title bigger"))
        let original = try XCTUnwrap(titles.firstIndex(of: "AIAssistant.DesignHistory.Original"))
        XCTAssertLessThan(newest, older)
        XCTAssertLessThan(older, original)
        XCTAssertTrue(titles.contains("Appearance"))
        var checks: [String] = []
        for id in ["version-0", "version-1", "version-2"] {
            let row = try element(id, in: runtime)
            var shown = false
            row.forEachDescendant { if $0.kind == .image && $0.style.image == "check" && !$0.style.hidden { shown = true } }
            if shown { checks.append(id) }
        }
        XCTAssertEqual(checks, ["version-1"])

        XCTAssertTrue(runtime.handle("open", [.string("version-1")]))
        _ = runtime.flush()
        XCTAssertEqual(done, [])
        XCTAssertTrue(runtime.handle("open", [.string("version-0")]))
        _ = runtime.flush()
        XCTAssertEqual(done, [.int(0)])
    }
}
