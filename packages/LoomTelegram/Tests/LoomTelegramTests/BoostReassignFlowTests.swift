import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class BoostReassignFlowTests: XCTestCase {
    private final class Stubs {
        var now = 1_000
        var updateTime: ((Value) -> Void)?
        var calls: [String] = []
        var result: ((Bool) -> Void)?
        var notice: XCTestExpectation?
    }

    private func slot(_ id: Int, peer: String, cooldownUntil: Int = 0) -> Value {
        .record([
            "id": .string("boost.\(id)"),
            "slot": .int(id),
            "peerId": .string(peer),
            "title": .string("Channel \(peer)"),
            "avatar": .string("peer:\(peer)"),
            "cooldownUntil": .int(cooldownUntil),
            "expirationDate": .string("November 30"),
        ])
    }

    private func runtime(_ stubs: Stubs, slots: [Value]) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let path = root.appendingPathComponent("BoostUI/Sources/BoostUI/Loom/boost.reassign.loom")
        let source = try String(contentsOf: path, encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("boostReassign.state") { _, _, update in
            update(.record([
                "ready": .bool(true),
                "title": .string("Destination"),
                "avatar": .string("peer:99"),
                "boostsPerGift": .int(3),
                "slots": .list(slots),
            ]))
            return {}
        }
        libraries.implementSource("time.now") { args, _, update in
            update(.int(stubs.now))
            stubs.updateTime = args[1].isTruthy ? update : nil
            return {}
        }
        libraries.implementAction("boostReassign.apply") { args, call in
            XCTAssertEqual(args[0], .string("reassigned"))
            stubs.calls.append("apply " + (args[1].asList ?? []).map(\.text).joined(separator: ","))
            stubs.result = { ok in call.send(args[0].text, [.bool(ok)]) }
        }
        libraries.implementAction("boostReassign.celebrate") { _, _ in stubs.calls.append("confetti") }
        libraries.implementAction("ui.toast") { args, _ in stubs.calls.append(args[0].text) }
        libraries.implementAction("ui.info") { args, _ in
            stubs.calls.append(args[0].text)
            stubs.notice?.fulfill()
        }
        libraries.implementAction("ui.done") { args, _ in
            XCTAssertTrue(args.isEmpty)
            stubs.calls.append("done")
            stubs.notice?.fulfill()
        }
        let localizations = DefaultEnvironment(strings: [
            "BoostReassign.Info": "Boost %1$@ and receive %2$@ boosts per gift",
            "BoostReassign.Status.AvailableIn": "Available in %@",
            "BoostReassign.Status.ExpiresOn": "Boost expires on %@",
            "BoostReassign.Success_other": "%d boosts are reassigned from %d other channels.",
        ])
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.meta["buttonEnabled"], .string("canReassign"))
        XCTAssertEqual(document.meta["returnKey"], .string("primary"))
        let runtime = LoomRuntime(document: document, environment: localizations, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func elements(_ runtime: LoomRuntime, where matches: (Element) -> Bool) -> [Element] {
        _ = runtime.flush()
        var found: [Element] = []
        runtime.root.forEachDescendant { if matches($0) { found.append($0) } }
        return found
    }

    private func row(_ runtime: LoomRuntime, _ id: String) throws -> Element {
        try XCTUnwrap(elements(runtime, where: { $0.style.id == id }).first, id)
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let row = try row(runtime, id)
        runtime.perform(action: try XCTUnwrap(row.style.onTap, id), on: row)
        _ = runtime.flush()
    }

    func testReassignsInRowOrderAndCountsDistinctChannels() throws {
        let stubs = Stubs()
        let runtime = try runtime(stubs, slots: [slot(1, peer: "10"), slot(2, peer: "10"), slot(3, peer: "20")])
        XCTAssertEqual(elements(runtime, where: { $0.style.id.hasPrefix("boost.") }).map(\.style.id), ["boost.1", "boost.2", "boost.3"])
        XCTAssertTrue(elements(runtime, where: { $0.kind == .text }).map(\.style.text).contains("Boost Destination and receive 3 boosts per gift"))
        XCTAssertEqual(runtime.value(of: "canReassign"), .bool(false))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertTrue(stubs.calls.isEmpty)

        try tap(runtime, "boost.2")
        try tap(runtime, "boost.1")
        try tap(runtime, "boost.3")
        try tap(runtime, "boost.3")
        XCTAssertEqual(runtime.value(of: "selected"), .list(["boost.2", "boost.1"]))
        XCTAssertEqual(runtime.value(of: "canReassign"), .bool(true))

        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertTrue(runtime.handle("primary"))
        try tap(runtime, "boost.3")
        XCTAssertEqual(stubs.calls, ["apply 1,2"])
        XCTAssertEqual(runtime.value(of: "selected"), .list(["boost.2", "boost.1"]))
        XCTAssertEqual(runtime.value(of: "canReassign"), .bool(false))

        stubs.notice = expectation(description: "Reassignment closes the modal")
        try XCTUnwrap(stubs.result)(true)
        waitForExpectations(timeout: 1)
        XCTAssertEqual(stubs.calls, ["apply 1,2", "confetti", "2 boosts are reassigned from 1 other channels.", "done"])
    }

    func testCooldownBlocksSelectionUntilTheExactExpiry() throws {
        let stubs = Stubs()
        let runtime = try runtime(stubs, slots: [slot(4, peer: "20", cooldownUntil: 1_065)])
        XCTAssertTrue(try row(runtime, "boost.4").style.disabled)
        XCTAssertTrue(elements(runtime, where: { $0.kind == .text }).map(\.style.text).contains("Available in 01:05"))
        try tap(runtime, "boost.4")
        XCTAssertTrue(runtime.handle("pick", ["boost.4"]))
        XCTAssertEqual(runtime.value(of: "selected"), .list([]))
        XCTAssertEqual(runtime.value(of: "canReassign"), .bool(false))

        stubs.now = 1_065
        try XCTUnwrap(stubs.updateTime)(.int(stubs.now))
        XCTAssertFalse(try row(runtime, "boost.4").style.disabled)
        XCTAssertTrue(elements(runtime, where: { $0.kind == .text }).map(\.style.text).contains("Boost expires on November 30"))
        try tap(runtime, "boost.4")
        XCTAssertEqual(runtime.value(of: "selected"), .list(["boost.4"]))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(stubs.calls, ["apply 4"])
    }

    func testFailedRequestKeepsSelectionAndAllowsRetry() throws {
        let stubs = Stubs()
        let runtime = try runtime(stubs, slots: [slot(1, peer: "10")])
        try tap(runtime, "boost.1")
        XCTAssertTrue(runtime.handle("primary"))

        stubs.notice = expectation(description: "The error is shown")
        try XCTUnwrap(stubs.result)(false)
        waitForExpectations(timeout: 1)
        XCTAssertEqual(stubs.calls, ["apply 1", "UnknownError"])
        XCTAssertEqual(runtime.value(of: "selected"), .list(["boost.1"]))
        XCTAssertEqual(runtime.value(of: "submitting"), .bool(false))
        XCTAssertEqual(runtime.value(of: "canReassign"), .bool(true))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(stubs.calls, ["apply 1", "UnknownError", "apply 1"])
    }
}
