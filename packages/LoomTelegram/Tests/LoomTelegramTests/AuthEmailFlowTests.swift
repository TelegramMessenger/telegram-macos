import XCTest
@testable import LoomCore
import LoomCompiler
import LoomTelegram

final class AuthEmailFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "a complete code (CodeEntryControl takeNext) calls takeNext(code) straight from the secret CodeField: authEmail.submit() only asks the field to submit, so the code never enters a state slot, a binding or an action argument",
        "typing or pasting a digit (CodeEntryControl takeError) calls takeError: authEmail.edit(); Delete doesn't",
        "Next runs control.invoke() through authEmail.submit(): submits a complete code, else focuses the first empty digit and shakes it",
        "locked: the code field is locked and Next is grey and inactive",
        "error invalidCode / expired / limitExceeded / generic: TwoStepAuth.EmailCodeInvalid / TwoStepAuth.EmailCodeExpired / Login.FloodWait / UnknownError, and the field shakes on every update carrying an error and keeps the code",
        "no error: the error label fades out",
        "the footer link (Login.New.Email.Footer with the email pattern, its asterisks shown as text) calls takeReset: authEmail.reset()",
        "server calls (performPasswordRecovery, the reset confirmation and performAccountReset) stay in AuthController's unchanged closures",
    ]

    private var calls: [String] = []
    private var update: ((Value) -> Void)?

    private func state(locked: Bool = false, error: String? = nil, latestFailure: String? = nil, errorRevision: Int? = nil) -> Value {
        .record(["ready": .bool(true), "locked": .bool(locked), "error": error.map(Value.string) ?? .null, "errorRevision": .int(errorRevision ?? (error == nil ? 0 : 1)), "latestFailure": (latestFailure ?? error).map(Value.string) ?? .null, "pattern": .string("a***@example.com")])
    }

    private func makeRuntime(_ initial: Value) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("AuthUI/Sources/AuthUI/Loom/auth.email.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("authEmail.state") { [unowned self] _, _, update in
            self.update = update
            update(initial)
            return {}
        }
        libraries.implementAction("authEmail.submit") { [unowned self] args, _ in self.calls.append("submit:\(args.count)") }
        libraries.implementAction("authEmail.edit") { [unowned self] _, _ in self.calls.append("edit") }
        libraries.implementAction("authEmail.reset") { [unowned self] _, _ in self.calls.append("reset") }
        libraries.implementAction("ui.shake") { [unowned self] args, _ in self.calls.append("shake:" + args[0].text + (args.count > 1 && args[1].isTruthy ? ":silent" : "")) }
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.meta["analytics"], .string("auth.email_code"))
        XCTAssertEqual(doc.meta["ready"], .string("data"))
        let runtime = LoomRuntime(document: doc, libraries: libraries, trust: .app)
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

    private func texts(_ runtime: LoomRuntime) -> [String] {
        var out: [String] = []
        func visit(_ e: Element) { if !e.style.text.isEmpty { out.append(e.style.text) }; e.children.forEach(visit) }
        visit(runtime.root)
        return out
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let element = try XCTUnwrap(find(runtime, id), id)
        runtime.perform(action: try XCTUnwrap(element.style.onTap), on: element)
        _ = runtime.flush()
    }

    private func type(_ runtime: LoomRuntime, length: Int, kind: String = "type") throws {
        let field = try XCTUnwrap(find(runtime, "code"))
        runtime.perform(action: try XCTUnwrap(field.style.onChange), on: field, arguments: [.record(["kind": .string(kind), "length": .int(length)])])
        _ = runtime.flush()
    }

    func testNextAsksTheCodeFieldToSubmit() throws {
        let runtime = try makeRuntime(state())
        let field = try XCTUnwrap(find(runtime, "code"))
        XCTAssertEqual(field.kind, .codeField)
        XCTAssertEqual(field.style.columns, 6)
        XCTAssertEqual(field.style.secretField, "authEmail.code")
        XCTAssertNil(field.style.binding)
        XCTAssertNil(field.style.onTap)
        XCTAssertFalse(runtime.document.state.contains { $0.name == "code" })
        try tap(runtime, "next")
        XCTAssertEqual(calls, ["submit:0"])
    }

    func testLockedStepIgnoresNext() throws {
        let runtime = try makeRuntime(state(locked: true))
        XCTAssertTrue(try XCTUnwrap(find(runtime, "code")).style.disabled)
        try type(runtime, length: 6)
        calls = []
        try tap(runtime, "next")
        XCTAssertEqual(calls, [])
    }

    func testCodeEventsReachTheFlow() throws {
        let runtime = try makeRuntime(state())
        try type(runtime, length: 1)
        try type(runtime, length: 0, kind: "delete")
        try type(runtime, length: 6, kind: "paste")
        XCTAssertEqual(calls, ["edit", "edit"])
    }

    func testEachErrorUpdateShakesKeepsTheCodeAndStaysWhileItFades() throws {
        let runtime = try makeRuntime(state())
        try type(runtime, length: 6)
        update?(state(error: "invalidCode"))
        _ = runtime.flush()
        XCTAssertEqual(calls, ["edit", "shake:code"])
        XCTAssertTrue(texts(runtime).contains("TwoStepAuth.EmailCodeInvalid"))
        update?(state(locked: true, error: "invalidCode", errorRevision: 2))
        _ = runtime.flush()
        XCTAssertEqual(calls.filter { $0 == "shake:code" }.count, 2)
        update?(state(latestFailure: "invalidCode", errorRevision: 2))
        _ = runtime.flush()
        XCTAssertTrue(texts(runtime).contains("TwoStepAuth.EmailCodeInvalid"))
        update?(state(error: "expired", errorRevision: 3))
        _ = runtime.flush()
        XCTAssertEqual(calls.filter { $0 == "shake:code" }.count, 3)
    }

    func testFooterLinkAsksToReset() throws {
        let runtime = try makeRuntime(state())
        let footer = try XCTUnwrap(find(runtime, "footer"))
        XCTAssertEqual(footer.style.markdown, "links", "the masked pattern keeps its asterisks")
        XCTAssertEqual(footer.style.lineLimit, 1)
        runtime.perform(action: try XCTUnwrap(footer.style.onLink), on: footer, arguments: [.string("")])
        _ = runtime.flush()
        XCTAssertEqual(calls, ["reset"])
    }

    func testEveryErrorKindHasItsText() throws {
        let expected = ["invalidCode": "TwoStepAuth.EmailCodeInvalid", "expired": "TwoStepAuth.EmailCodeExpired", "limitExceeded": "Login.FloodWait", "generic": "UnknownError"]
        for (kind, text) in expected {
            let runtime = try makeRuntime(state(error: kind))
            XCTAssertTrue(texts(runtime).contains(text), kind)
        }
    }

    func testNextIsDisabledOnlyWhileLocked() throws {
        XCTAssertFalse(try XCTUnwrap(find(try makeRuntime(state()), "next")).style.disabled)
        XCTAssertTrue(try XCTUnwrap(find(try makeRuntime(state(locked: true)), "next")).style.disabled)
    }
}
