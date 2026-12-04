import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class BusinessTimezonesFlowTests: XCTestCase {
    private final class Calls {
        var results: [Value] = []
        var passedKeys = 0
    }

    private let london: Value = .record(["id": "Europe/London", "title": "London", "utcOffset": .int(0)])
    private let kathmandu: Value = .record(["id": "Asia/Kathmandu", "title": "Kathmandu", "utcOffset": .int(20700)])
    private let newYork: Value = .record(["id": "America/New_York", "title": "New York", "utcOffset": .int(-18000)])

    private func makeRuntime(_ calls: Calls, zones: [Value]? = nil, selected: Value? = nil) throws -> LoomRuntime {
        let libraries = LoomTelegramLibraries.registry()
        let data: Value = .record([
            "ready": .bool(true),
            "timezones": .list(zones ?? [london, kathmandu, newYork]),
            "selected": selected ?? london,
        ])
        libraries.implementSource("businessTimezones.state") { _, _, update in
            update(data)
            return {}
        }
        libraries.implementAction("ui.done") { args, _ in
            XCTAssertEqual(args.count, 1)
            calls.results.append(contentsOf: args)
        }
        libraries.implementAction("ui.pass") { _, _ in calls.passedKeys += 1 }

        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let url = root.appendingPathComponent("BusinessUI/Sources/BusinessUI/Loom/business.timezones.loom")
        let source = try String(contentsOf: url, encoding: .utf8)
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let environment = DefaultEnvironment(strings: ["Business.Hours.UTC": "UTC"])
        let runtime = LoomRuntime(document: document, environment: environment, lazy: false, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func elements(_ runtime: LoomRuntime) -> [Element] {
        var result: [Element] = []
        runtime.root.forEachDescendant { result.append($0) }
        return result
    }

    private func zoneIDs(_ runtime: LoomRuntime) -> [String] {
        elements(runtime).map(\.style.id).filter { $0.hasPrefix("timezone.") }
    }

    func testSelectionAndTapReturnTheSuppliedZone() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls)
        XCTAssertEqual(zoneIDs(runtime), ["timezone.Europe/London", "timezone.Asia/Kathmandu", "timezone.America/New_York"])
        let londonRow = try XCTUnwrap(elements(runtime).first { $0.style.id == "timezone.Europe/London" })
        XCTAssertEqual(londonRow.style.accessibilityRole, "radioButton")
        XCTAssertEqual(londonRow.style.accessibilityValue, .bool(true))
        let kathmanduRow = try XCTUnwrap(elements(runtime).first { $0.style.id == "timezone.Asia/Kathmandu" })
        XCTAssertEqual(kathmanduRow.style.accessibilityValue, .bool(false))
        runtime.perform(action: try XCTUnwrap(kathmanduRow.style.onTap), on: kathmanduRow)
        XCTAssertEqual(calls.results, [.record(["id": "Asia/Kathmandu", "title": "Kathmandu", "offset": .int(20700), "utc": "UTC+5.75"])])
    }

    func testSearchMatchesNamesAndFormattedOffsetsAndCanBeCleared() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls)
        let search = try XCTUnwrap(elements(runtime).first { $0.style.id == "search" })
        XCTAssertEqual(search.kind, .searchField)
        for (query, expected) in [("w Yo", "America/New_York"), ("uTc+5.75", "Asia/Kathmandu"), ("London, UTC+0", "Europe/London")] {
            runtime.set("query", .string(query))
            _ = runtime.flush()
            XCTAssertEqual(zoneIDs(runtime), ["timezone." + expected])
        }
        runtime.set("query", "")
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "query"), .string(""))
        XCTAssertEqual(zoneIDs(runtime).count, 3)
        XCTAssertTrue(calls.results.isEmpty)
    }

    func testReturnConfirmsOriginalSelectionEvenWhenSearchHasNoResults() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls, zones: [kathmandu], selected: london)
        runtime.set("query", "Atlantis")
        _ = runtime.flush()
        XCTAssertTrue(zoneIDs(runtime).isEmpty)
        XCTAssertTrue(elements(runtime).contains { $0.style.id == "empty" })
        XCTAssertTrue(runtime.handle("key", ["return"]))
        XCTAssertEqual(calls.results, [.record(["id": "Europe/London", "title": "London", "offset": .int(0), "utc": "UTC+0"])])
        XCTAssertEqual(runtime.value(of: "query"), .string("Atlantis"))
    }

    func testEmptyListKeepsSearchAndPassesUnrelatedKeys() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls, zones: [])
        XCTAssertTrue(elements(runtime).contains { $0.style.id == "search" })
        XCTAssertTrue(elements(runtime).contains { $0.style.id == "empty" })
        XCTAssertTrue(zoneIDs(runtime).isEmpty)
        XCTAssertTrue(runtime.handle("key", ["search"]))
        XCTAssertEqual(calls.passedKeys, 1)
        XCTAssertTrue(calls.results.isEmpty)
    }
}
