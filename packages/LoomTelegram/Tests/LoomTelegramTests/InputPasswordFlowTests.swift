import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class InputPasswordFlowTests: XCTestCase {
    private final class Calls {
        var checks: [[Value]] = []
        var cancellations = 0
        var shakes: [[Value]] = []
        var results: [[Value]] = []
    }

    private func screen(_ calls: Calls) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("InputDataUI/Sources/InputDataUI/Loom/input.password.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("password.check") { args, _, _ in
            if args[1] == .null { return {} }
            calls.checks.append(args)
            return { calls.cancellations += 1 }
        }
        libraries.implementAction("ui.shake") { args, _ in calls.shakes.append(args) }
        libraries.implementAction("ui.done") { args, _ in calls.results.append(args) }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.meta["presentation"], .string("modal"))
        XCTAssertEqual(document.meta["button"], .string("Navigation.Done"))
        XCTAssertEqual(document.meta["closeButton"], .bool(true))
        XCTAssertEqual(document.meta["width"], .int(300))
        XCTAssertEqual(document.meta["height"], .int(300))
        XCTAssertEqual(document.meta["returnKey"], .string("primary"))
        XCTAssertEqual(document.meta["analytics"], .string("app.password_prompt"))
        let runtime = LoomRuntime(document: document, initialState: ["description": .string("**Enter your password**")], libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func elements(_ runtime: LoomRuntime, where match: (Element) -> Bool) -> [Element] {
        _ = runtime.flush()
        var out: [Element] = []
        func visit(_ element: Element) {
            if match(element) { out.append(element) }
            element.children.forEach(visit)
        }
        visit(runtime.root)
        return out
    }

    private func field(_ runtime: LoomRuntime) throws -> Element {
        _ = runtime.flush()
        func find(_ element: Element) -> Element? {
            if element.style.id == "password" { return element }
            return element.children.lazy.compactMap(find).first
        }
        return try XCTUnwrap(find(runtime.root))
    }

    private func submit(_ runtime: LoomRuntime, field input: Element) throws {
        runtime.perform(action: try XCTUnwrap(input.style.onTap), on: input)
        _ = runtime.flush()
    }

    private func attempt(_ id: Int) -> [Value] {
        [.string("checked"), .int(id)]
    }

    private func edit(_ runtime: LoomRuntime, _ input: Element, length: Int) throws {
        runtime.perform(action: try XCTUnwrap(input.style.onChange), on: input, arguments: [.record(["kind": .string("type"), "length": .int(length)])])
        _ = runtime.flush()
    }

    func testSecureFieldSubmitsExactValueOnceAndClosesOnSuccess() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        let input = try field(runtime)
        XCTAssertEqual(input.kind, .textField)
        XCTAssertTrue(input.style.secure)
        XCTAssertEqual(input.style.placeholder, "InputPasswordController.Placeholder")
        XCTAssertEqual(input.style.secretField, "input.password")
        XCTAssertNil(input.style.binding)
        XCTAssertFalse(runtime.document.state.contains { $0.name == "value" })
        try edit(runtime, input, length: 256)
        XCTAssertTrue(runtime.handle("primary"))
        _ = runtime.flush()
        XCTAssertEqual(calls.checks, [])
        XCTAssertEqual(calls.shakes, [[.string("password")]])

        try edit(runtime, input, length: 9)
        try submit(runtime, field: input)
        XCTAssertTrue(runtime.handle("primary"))
        _ = runtime.flush()
        XCTAssertEqual(calls.checks, [attempt(1)])

        XCTAssertTrue(runtime.handle("checked", [.int(1), .string("success"), .null]))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "attempt"), .null)
        XCTAssertEqual(runtime.value(of: "valueLength"), .int(0))
        XCTAssertEqual(calls.results.count, 1)
        XCTAssertTrue(calls.results.first?.allSatisfy { $0 == .null } == true)
        XCTAssertEqual(calls.shakes, [[.string("password")]])
    }

    func testWrongGenericAndCustomErrorsShakeAndEditingClearsTheMessage() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        let input = try field(runtime)
        let failures: [(String, Value, String)] = [
            ("wrong", .null, "InputPasswordController.Error.WrongPassword"),
            ("generic", .null, "UnknownError"),
            ("custom", .string("Try later"), "Try later"),
        ]
        for (i, failure) in failures.enumerated() {
            try edit(runtime, input, length: 7)
            XCTAssertEqual(runtime.value(of: "error"), .string(""))
            XCTAssertTrue(runtime.handle("primary"))
            _ = runtime.flush()
            XCTAssertTrue(runtime.handle("checked", [.int(i + 1), .string(failure.0), failure.1]))
            _ = runtime.flush()
            XCTAssertEqual(runtime.value(of: "error"), .string(failure.2))
            XCTAssertEqual(runtime.value(of: "attempt"), .null)
        }
        XCTAssertEqual(calls.checks, [attempt(1), attempt(2), attempt(3)])
        XCTAssertEqual(calls.shakes, Array(repeating: [.string("password")], count: 3))
        XCTAssertEqual(calls.results, [])
    }

    func testCancellationRetriesTheSameValueAndIgnoresSupersededReplies() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        let input = try field(runtime)
        try submit(runtime, field: input)
        XCTAssertTrue(runtime.handle("checked", [.int(1), .string("cancelled"), .null]))
        try submit(runtime, field: input)
        XCTAssertEqual(calls.checks, [attempt(1), attempt(2)])
        XCTAssertEqual(calls.cancellations, 1)
        XCTAssertTrue(runtime.handle("checked", [.int(1), .string("success"), .null]))

        try edit(runtime, input, length: 6)
        XCTAssertTrue(runtime.handle("checked", [.int(2), .string("wrong"), .null]))
        XCTAssertEqual(runtime.value(of: "error"), .string(""))
        XCTAssertEqual(runtime.value(of: "attempt"), .null)
        XCTAssertEqual(calls.shakes, [])
        XCTAssertEqual(calls.results, [])
    }

    func testClosingOrPoppingDisposesTheCheckAndClearsThePassword() throws {
        for (event, results) in [("close", 1), ("removed", 0)] {
            let calls = Calls()
            let runtime = try screen(calls)
            let input = try field(runtime)
            try edit(runtime, input, length: 6)
            try submit(runtime, field: input)
            XCTAssertTrue(runtime.handle("primary"))
            XCTAssertTrue(runtime.handle(event))
            _ = runtime.flush()
            XCTAssertEqual(calls.cancellations, 1)
            XCTAssertEqual(runtime.value(of: "attempt"), .null)
            XCTAssertEqual(runtime.value(of: "valueLength"), .int(0))
            XCTAssertTrue(runtime.handle("checked", [.int(1), .string("wrong"), .null]))
            XCTAssertTrue(runtime.handle("checked", [.int(1), .string("success"), .null]))
            XCTAssertEqual(calls.shakes, [])
            XCTAssertEqual(calls.results.count, results)
        }
    }

    func testFormMatchesLegacyKeysLimitCounterAndOrder() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        let initial = elements(runtime) { $0.kind == .textField || $0.kind == .text }
        XCTAssertEqual(initial.map(\.kind), [.textField, .text])
        XCTAssertEqual(initial[0].style.id, "password")
        XCTAssertTrue(initial[0].style.secure)
        XCTAssertEqual(initial[0].style.placeholder, "InputPasswordController.Placeholder")
        XCTAssertEqual(initial[1].style.text, "**Enter your password**")
        XCTAssertEqual(initial[1].style.markdown, "")

        let input = try field(runtime)
        try edit(runtime, input, length: 6)
        XCTAssertTrue(runtime.handle("primary"))
        _ = runtime.flush()
        XCTAssertTrue(runtime.handle("checked", [.int(1), .string("wrong"), .null]))
        let errored = elements(runtime) { $0.kind == .textField || $0.kind == .text }
        XCTAssertEqual(errored.map(\.kind), [.textField, .text, .text])
        XCTAssertEqual(errored[1].style.text, "InputPasswordController.Error.WrongPassword")
        XCTAssertEqual(errored[2].style.text, "**Enter your password**")

        try edit(runtime, input, length: 180)
        let nearLimit = elements(runtime) { $0.kind == .textField || $0.kind == .text }
        XCTAssertEqual(nearLimit.map(\.kind), [.textField, .text, .text])
        XCTAssertEqual(nearLimit[1].style.text, "75")
        XCTAssertEqual(nearLimit[2].style.text, "**Enter your password**")
    }
}
