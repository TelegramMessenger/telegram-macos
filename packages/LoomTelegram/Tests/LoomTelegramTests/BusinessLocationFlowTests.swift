import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

final class BusinessLocationFlowTests: XCTestCase {
    private func source() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("BusinessUI/Sources/BusinessUI/Loom/business.location.loom"), encoding: .utf8)
    }

    private func find(_ runtime: LoomRuntime, _ match: (Element) -> Bool) -> [Element] {
        var found: [Element] = []
        func visit(_ e: Element) { if match(e) { found.append(e) }; e.children.forEach(visit) }
        visit(runtime.root)
        return found
    }

    private func make(location: Value, address: String, _ calls: @escaping (String) -> Void) throws -> LoomRuntime {
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("business.location") { _, _, update in update(location); return {} }
        libraries.implementSource("business.address") { _, _, update in update(.string(address)); return {} }
        libraries.implementAction("business.pickLocation") { args, _ in calls("pick:" + args.map { $0.text }.joined(separator: ",")) }
        libraries.implementAction("business.geocode") { args, _ in calls("geocode:" + args.map { $0.text }.joined(separator: ",")) }
        libraries.implementAction("business.saveLocation") { args, _ in calls("save:" + args.map { $0.text }.joined(separator: ",")) }
        libraries.implementAction("ui.shake") { args, _ in calls("shake:" + args[0].text) }
        libraries.implementAction("ui.toast") { args, _ in calls("toast:" + args[0].text) }
        libraries.implementAction("ui.done") { _, _ in calls("done") }
        let source = try source()
        XCTAssertThrowsError(try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .user), "business.location needs app trust")
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.meta["done"]?.asString, "Navigation.Done")
        XCTAssertEqual(doc.meta["doneEnabled"]?.asString, "changed")
        XCTAssertEqual(doc.meta["analytics"]?.asString, "settings.business.location")
        let runtime = LoomRuntime(document: doc, environment: DefaultEnvironment(strings: ["Business.Updated": "Updated"]), libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let e = try XCTUnwrap(find(runtime) { $0.style.id == id }.first, id)
        runtime.perform(action: try XCTUnwrap(e.style.onTap), on: e)
        _ = runtime.flush()
    }

    func testPickingAMapPointGeocodesAnEmptyAddressAndSaves() throws {
        var calls: [String] = []
        let empty: Value = .record(["ready": .bool(true), "lat": .null, "lon": .null, "saved": .null])
        let runtime = try make(location: empty, address: "") { calls.append($0) }
        XCTAssertEqual(runtime.value(of: "changed"), .bool(false))
        XCTAssertTrue(find(runtime) { $0.kind == .media && $0.style.image.hasPrefix("map:") }.isEmpty, "no map before a point is picked")

        try tap(runtime, "map")
        XCTAssertEqual(calls, ["pick:picked,,"])

        calls = []
        XCTAssertTrue(runtime.handle("picked", [.double(41.3), .double(69.2)]))
        _ = runtime.flush()
        XCTAssertEqual(calls, ["geocode:geocoded,41.3,69.2"])
        XCTAssertEqual(find(runtime) { $0.kind == .media && $0.style.image.hasPrefix("map:") }.map { $0.style.image }, ["map:41.3,69.2"])
        XCTAssertEqual(runtime.value(of: "changed"), .bool(false), "a point without an address is not a location")

        runtime.handle("done")
        _ = runtime.flush()
        XCTAssertEqual(calls.last, "shake:address")

        calls = []
        runtime.handle("geocoded", [.string("Main St 1")])
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "address"), .string("Main St 1"))
        XCTAssertEqual(runtime.value(of: "changed"), .bool(true))
        runtime.handle("done")
        _ = runtime.flush()
        XCTAssertEqual(calls, ["save:Main St 1,41.3,69.2", "toast:Updated", "done"])
    }

    func testRemovingTheMapPointKeepsTheAddressAndTypingMarksChanges() throws {
        var calls: [String] = []
        let saved: Value = .record(["address": .string("Old St"), "lat": .double(1.5), "lon": .double(2.5)])
        let located: Value = .record(["ready": .bool(true), "lat": .double(1.5), "lon": .double(2.5), "saved": saved])
        let runtime = try make(location: located, address: "Old St") { calls.append($0) }
        XCTAssertEqual(runtime.value(of: "changed"), .bool(false))
        XCTAssertEqual(find(runtime) { $0.kind == .media && $0.style.image.hasPrefix("map:") }.count, 1)

        try tap(runtime, "remove")
        XCTAssertTrue(find(runtime) { $0.kind == .media && $0.style.image.hasPrefix("map:") }.isEmpty)
        XCTAssertTrue(find(runtime) { $0.style.id == "remove" }.isEmpty)
        XCTAssertEqual(runtime.value(of: "address"), .string("Old St"))
        XCTAssertEqual(runtime.value(of: "changed"), .bool(true))

        runtime.handle("picked", [.double(1.5), .double(2.5)])
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "changed"), .bool(false))
        XCTAssertFalse(calls.contains { $0.hasPrefix("geocode") }, "an address is kept when a point is picked")

        runtime.set("address", .string(""))
        runtime.handle("input", [.string("address"), .string("")])
        _ = runtime.flush()
        runtime.handle("done")
        _ = runtime.flush()
        XCTAssertEqual(calls.last, "shake:address")
    }
}
