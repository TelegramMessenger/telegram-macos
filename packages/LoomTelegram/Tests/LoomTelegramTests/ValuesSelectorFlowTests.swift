import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class ValuesSelectorFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "one row per value; clicking a row hands that value to the caller and closes",
        "a search field above the list when there are more than 10 values; a value matches when one of its words starts with the query, ignoring case",
        "Return closes without a value (legacy's selection was never preset); the close button closes",
        "the caller's title; analytics screen app.value_picker",
    ]

    private final class Stubs {
        var calls: [String] = []
    }

    private func value(_ title: String) -> Value {
        .record(["title": .string(title), "words": .list(title.split(separator: " ").map { .string($0.lowercased()) })])
    }

    private func runtime(_ stubs: Stubs, titles: [String]) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let path = root.appendingPathComponent("InputDataUI/Sources/InputDataUI/Loom/input.values.loom")
        let source = try String(contentsOf: path, encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementAction("ui.done") { args, _ in stubs.calls.append(args.first.map { "done \($0.asInt ?? -1)" } ?? "done") }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.meta["analytics"], .string("app.value_picker"))
        XCTAssertEqual(document.meta["returnKey"], .string("primary"))
        XCTAssertEqual(document.meta["closeButton"], .bool(true))
        let runtime = LoomRuntime(document: document, initialState: ["values": .list(titles.map(value))], libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func ids(_ runtime: LoomRuntime) -> [String] {
        _ = runtime.flush()
        var found: [String] = []
        runtime.root.forEachDescendant { if $0.style.id.hasPrefix("value-") { found.append($0.style.id) } }
        return found
    }

    private func element(_ runtime: LoomRuntime, _ id: String) -> Element? {
        _ = runtime.flush()
        var found: Element?
        runtime.root.forEachDescendant { if found == nil, $0.style.id == id { found = $0 } }
        return found
    }

    func testPickHandsTheIndexOnce() throws {
        let stubs = Stubs()
        let runtime = try runtime(stubs, titles: ["Passport", "Driver License", "ID Card"])
        XCTAssertNil(element(runtime, "search"))
        XCTAssertEqual(ids(runtime), ["value-0", "value-1", "value-2"])
        let row = try XCTUnwrap(element(runtime, "value-1"))
        runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
        runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
        _ = runtime.flush()
        XCTAssertEqual(stubs.calls, ["done 1"])
    }

    func testSearchMatchesWordPrefixes() throws {
        let stubs = Stubs()
        let titles = ["United States", "United Kingdom", "Germany", "France", "Spain", "Italy", "Netherlands", "Belgium", "Austria", "Poland", "South Korea"]
        let runtime = try runtime(stubs, titles: titles)
        XCTAssertNotNil(element(runtime, "search"))
        runtime.set("query", .string("Kor"))
        XCTAssertEqual(ids(runtime), ["value-10"])
        runtime.set("query", .string("uni"))
        XCTAssertEqual(ids(runtime), ["value-0", "value-1"])
        runtime.set("query", .string(""))
        XCTAssertEqual(ids(runtime).count, 11)
    }

    func testReturnClosesWithoutValue() throws {
        let stubs = Stubs()
        let runtime = try runtime(stubs, titles: ["A"])
        XCTAssertTrue(runtime.handle("primary"))
        _ = runtime.flush()
        XCTAssertEqual(stubs.calls, ["done"])
    }
}
