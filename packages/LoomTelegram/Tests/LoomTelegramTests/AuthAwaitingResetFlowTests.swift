import XCTest
@testable import LoomCore
import LoomCompiler
import LoomTelegram

final class AuthAwaitingResetFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "explanation: the account's formatted phone in bold, then 'will be able to reset' while waiting or 'can reset now' when over",
        "countdown: days, hours and minutes (a minute floor while seconds remain), ticking each second, hidden once the wait is over",
        "Reset: grey and inactive while the wait runs; when over it hands off to the sign-in flow (confirm, reset with progress, error alert)",
    ]
    private var calls: [String] = []
    private var clock = 1_000_000
    private var clockUpdate: ((Value) -> Void)?

    private func makeRuntime(protectedUntil: Int) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("AuthUI/Sources/AuthUI/Loom/auth.awaitingreset.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("time.now") { [unowned self] _, _, update in
            clockUpdate = update
            update(.int(clock))
            return {}
        }
        libraries.implementSource("awaitingReset.state") { _, _, update in
            update(.record(["ready": .bool(true), "protectedUntil": .int(protectedUntil), "number": .string("+1 555 123 4567")]))
            return {}
        }
        libraries.implementAction("awaitingReset.reset") { [unowned self] _, _ in self.calls.append("reset") }
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.meta["analytics"], .string("auth.reset_wait"))
        XCTAssertEqual(doc.meta["ready"], .string("data"))
        let environment = DefaultEnvironment(strings: [
            "Login.New.Reset.Info": "**%@** %@",
            "Login.New.Reset.WillAble": "will be able to reset",
            "Login.New.Reset.Able": "can reset now",
        ])
        let runtime = LoomRuntime(document: doc, environment: environment, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func find(_ runtime: LoomRuntime, _ id: String) -> Element? {
        var found: Element?
        func visit(_ e: Element) { if found == nil { if e.style.id == id { found = e } else { e.children.forEach(visit) } } }
        visit(runtime.root)
        return found
    }

    private func explanationSpans(_ element: Element) -> [Value]? {
        if let spans = element.style.spans.asList, case let .record(first)? = spans.first, first["text"] == .string("+1 555 123 4567") {
            return spans
        }
        return element.children.lazy.compactMap(explanationSpans).first
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let element = try XCTUnwrap(find(runtime, id), id)
        runtime.perform(action: try XCTUnwrap(element.style.onTap), on: element)
        _ = runtime.flush()
    }

    func testResetWaitsForTheProtectionToEnd() throws {
        XCTAssertEqual(Self.legacyBehaviour.count, 3)
        let runtime = try makeRuntime(protectedUntil: clock + 3 * 86400 + 7200)
        try tap(runtime, "reset")
        XCTAssertTrue(calls.isEmpty)
        XCTAssertEqual(explanationSpans(runtime.root), [
            ["text": "+1 555 123 4567", "size": 15.0, "weight": "medium", "color": "secondary"],
            ["text": " will be able to reset", "size": 13.5, "weight": "regular", "color": "secondary"],
        ])
        XCTAssertNotEqual(runtime.value(of: "now"), nil)
    }

    func testCountdownHidesAndResetEnablesAtTheDeadline() throws {
        let runtime = try makeRuntime(protectedUntil: clock + 1)
        XCTAssertEqual(try XCTUnwrap(find(runtime, "countdown")).style.opacity, 1)
        XCTAssertTrue(try XCTUnwrap(find(runtime, "reset")).style.disabled)

        clock += 1
        clockUpdate?(.int(clock))
        _ = runtime.flush()
        XCTAssertEqual(try XCTUnwrap(find(runtime, "countdown")).style.opacity, 0)
        XCTAssertFalse(try XCTUnwrap(find(runtime, "reset")).style.disabled)
        try tap(runtime, "reset")
        XCTAssertEqual(calls, ["reset"])
    }

    func testResetWhenTheProtectionIsOver() throws {
        let runtime = try makeRuntime(protectedUntil: 0)
        let spans = try XCTUnwrap(explanationSpans(runtime.root))
        XCTAssertEqual(LoomSpans.plainText(.list(spans)), "+1 555 123 4567 can reset now")
        try tap(runtime, "reset")
        XCTAssertEqual(calls, ["reset"])
    }
}
