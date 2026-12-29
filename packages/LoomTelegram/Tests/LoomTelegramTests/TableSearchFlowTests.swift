import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class TableSearchFlowTests: XCTestCase {
    static let screen = """
    import ui
    import probe
    meta search = "searching"
    meta rightButton = "bar"
    state searching = false
    state query = ""
    state peers = [] from probe.peers()
    state linked = "" from probe.linked()
    state bar = ["image": "icon.chatSearch", "label": "VoiceOver.Common.Search", "hidden": true]
    func matches(p) = query == "" || substring(lower(p.title), 0, count(query)) == lower(query)
    on change(name) { bar["hidden"] = linked != "" || count(peers) < 5 }
    on rightButton() { searching = !searching }
    on search(text) { query = text }
    on key(name) {
        let found = filter(peers, p => matches(p))
        if name == "delete" && linked != "" {
            probe.unlink(linked)
        } else if name == "search" {
            if linked == "" && count(peers) > 5 { searching = !searching }
        } else if name == "return" && linked == "" && query != "" && count(found) == 1 {
            probe.setup(found[0].id)
        } else {
            ui.pass()
        }
    }
    Screen {
        Card {
            for p in filter(peers, p => matches(p)) key p.id { Row(id: p.id) { RowTitle(text: p.title); Spacer() } }
        }
    }
    """

    final class Probe {
        var calls: [String] = []
        var peers: ((Value) -> Void)?
        var linked: ((Value) -> Void)?
    }

    func make(_ probe: Probe) throws -> LoomRustSession {
        let libraries = LoomTelegramLibraries.registry().merged(with: LoomLibraries([LoomLibrary(name: "probe", summary: "test", functions: [
            LoomFunction("peers", kind: .source, summary: "test"),
            LoomFunction("linked", kind: .source, summary: "test"),
            LoomFunction("unlink", ["id"], kind: .action, summary: "test"),
            LoomFunction("setup", ["id"], kind: .action, summary: "test"),
        ])]))
        libraries.implementSource("probe.peers") { [unowned probe] _, _, update in
            probe.peers = update
            return {}
        }
        libraries.implementSource("probe.linked") { [unowned probe] _, _, update in
            probe.linked = update
            return {}
        }
        libraries.implementAction("probe.unlink") { [unowned probe] args, _ in probe.calls.append("unlink:" + args[0].text) }
        libraries.implementAction("probe.setup") { [unowned probe] args, _ in probe.calls.append("setup:" + args[0].text) }
        libraries.implementAction("ui.pass") { [unowned probe] _, _ in probe.calls.append("pass") }
        let doc = try Document(data: LoomCompiler.compile(TableSearchFlowTests.screen, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.meta["search"]?.asString, "searching")
        XCTAssertEqual(doc.meta["rightButton"]?.asString, "bar")
        let runtime = LoomRustSession(document: doc, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    func peers(_ titles: [String]) -> Value {
        .list(titles.enumerated().map { .record(["id": .string("p\($0.offset)"), "title": .string($0.element)]) })
    }

    func hidden(_ runtime: LoomRustSession) -> Bool {
        guard case let .record(bar)? = runtime.value(of: "bar") else { return true }
        return bar["hidden"]?.isTruthy ?? true
    }

    func rows(_ runtime: LoomRustSession) -> [String] {
        var out: [String] = []
        func visit(_ e: Element) {
            let id = e.style.id
            if id.hasPrefix("p"), e.kind != .forEach { out.append(id) }
            e.children.forEach(visit)
        }
        visit(runtime.root)
        return out
    }

    func testSourcesRunChangeSoTheBarButtonFollowsTheirData() throws {
        let probe = Probe()
        let runtime = try make(probe)
        XCTAssertTrue(hidden(runtime))
        probe.peers?(peers(["Alpha", "Beta", "Gamma", "Delta", "Epsilon", "Zeta"]))
        _ = runtime.flush()
        XCTAssertFalse(hidden(runtime), "six candidates and no linked group show the search button, with no host code")
        probe.linked?(.string("g1"))
        _ = runtime.flush()
        XCTAssertTrue(hidden(runtime))
        probe.linked?(.string(""))
        probe.peers?(peers(["Alpha", "Beta"]))
        _ = runtime.flush()
        XCTAssertTrue(hidden(runtime))
    }

    func testChangeRunsOnlyForNewSourceValues() throws {
        let doc = try LoomCompiler.compile("import probe\nstate v = 0 from probe.watch()\nstate other = 0\nstate log = []\non change(name) { log.append(name) }\nText(\"\\(v)\")", libraries: LoomLibraries([LoomLibrary(name: "probe", summary: "test", functions: [LoomFunction("watch", kind: .source, summary: "test")])]).merged(with: .standard), trust: .untrusted)
        var emit: ((Value) -> Void)?
        let libraries = LoomLibraries([LoomLibrary(name: "probe", summary: "test", functions: [LoomFunction("watch", kind: .source, summary: "test")])]).merged(with: .standard)
        libraries.implementSource("probe.watch") { _, _, update in
            emit = update
            update(.int(0))
            return {}
        }
        let runtime = LoomRustSession(document: doc, libraries: libraries, trust: .untrusted)
        runtime.activateSources()
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "log"), .list([]), "a first value equal to the initial one changes nothing")
        emit?(.int(1))
        emit?(.int(1))
        runtime.set("other", .int(5))
        runtime.set("v", .int(9))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "log"), .list([.string("v")]), "repeated values and host or handler writes run no change")
    }

    func testSearchFiltersAndKeysActOrPass() throws {
        let probe = Probe()
        let runtime = try make(probe)
        probe.peers?(peers(["Alpha", "Beta", "Gamma", "Delta", "Epsilon", "Zeta"]))
        _ = runtime.flush()
        XCTAssertEqual(rows(runtime).count, 6)

        XCTAssertTrue(runtime.handle("key", [.string("search")]))
        XCTAssertEqual(runtime.value(of: "searching"), .bool(true), "Cmd+F opens the search band")
        XCTAssertEqual(probe.calls, [])

        runtime.handle("search", [.string("g")])
        _ = runtime.flush()
        XCTAssertEqual(rows(runtime), ["p2"])
        runtime.handle("key", [.string("return")])
        XCTAssertEqual(probe.calls, ["setup:p2"], "Return picks the only filtered group")

        probe.calls = []
        runtime.handle("search", [.string("")])
        runtime.handle("key", [.string("return")])
        runtime.handle("key", [.string("delete")])
        XCTAssertEqual(probe.calls, ["pass", "pass"], "with nothing to act on the keys go on (Backspace still edits the field)")

        probe.calls = []
        probe.linked?(.string("g1"))
        _ = runtime.flush()
        runtime.handle("key", [.string("delete")])
        XCTAssertEqual(probe.calls, ["unlink:g1"])

        probe.calls = []
        runtime.handle("key", [.string("search")])
        XCTAssertEqual(runtime.value(of: "searching"), .bool(true), "with a linked group Cmd+F is taken but does nothing, as legacy")
        XCTAssertEqual(probe.calls, [])

        runtime.handle("rightButton")
        XCTAssertEqual(runtime.value(of: "searching"), .bool(false))
    }
}
