import XCTest
@testable import LoomCore
import LoomCompiler
import LoomTelegram

final class AuthPasswordEntryFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "Next calls authPassword.submit with no argument and Return reaches the session through the secret field: the password goes from the native field to takeNext(password) without a state slot, a binding or an action argument",
        "Next or Return with an empty password does nothing",
        "locked: Next and Return do nothing and Next is grey and inactive",
        "every edit calls takeError: authPassword.edit()",
        "error invalidPassword / limitExceeded / generic: PASSWORD_HASH_INVALID / Login.FloodWait / Login.Error.Undefined, and the input box shakes",
        "the placeholder is the password hint, or Login.New.Password.Placeholder without one",
        "the eye button reveals and hides the password (plain or secure field)",
        "the link calls takeForgot(reset): Login.PasswordForgot first, Login.ResetAccountText once the flow reports the recovery email failed",
        "server calls (authorizeWithPassword, the recovery code request, the reset confirmation) stay in AuthController's unchanged closures",
    ]

    private var calls: [String] = []
    private var update: ((Value) -> Void)?

    private func state(locked: Bool = false, error: String? = nil, revision: Int = 0, hint: String? = nil, recoveryFailed: Bool = false) -> Value {
        .record(["ready": .bool(true), "locked": .bool(locked), "error": error.map(Value.string) ?? .null, "errorRevision": .int(revision), "hint": hint.map(Value.string) ?? .null, "recoveryFailed": .bool(recoveryFailed)])
    }

    private func makeRuntime(_ initial: Value) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("AuthUI/Sources/AuthUI/Loom/auth.password.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("authPassword.state") { [unowned self] _, _, update in
            self.update = update
            update(initial)
            return {}
        }
        libraries.implementAction("authPassword.submit") { [unowned self] args, _ in self.calls.append("submit:\(args.count)") }
        libraries.implementAction("authPassword.edit") { [unowned self] _, _ in self.calls.append("edit") }
        libraries.implementAction("authPassword.forgot") { [unowned self] _, _ in self.calls.append("forgot") }
        libraries.implementAction("ui.shakeWhole") { [unowned self] args, _ in self.calls.append("shake:" + (args.first?.text ?? "")) }
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.meta["analytics"], .string("auth.password"))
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

    private func images(_ runtime: LoomRuntime) -> [String] {
        var out: [String] = []
        func visit(_ e: Element) { if !e.style.image.isEmpty { out.append(e.style.image) }; e.children.forEach(visit) }
        visit(runtime.root)
        return out
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let element = try XCTUnwrap(find(runtime, id), id)
        runtime.perform(action: try XCTUnwrap(element.style.onTap), on: element)
        _ = runtime.flush()
    }

    private func edit(_ runtime: LoomRuntime, _ text: String) throws {
        let field = try XCTUnwrap(find(runtime, "password"))
        runtime.perform(action: try XCTUnwrap(field.style.onChange), on: field, arguments: [.record(["kind": .string("type"), "length": .int(text.count)])])
        _ = runtime.flush()
    }

    func testNextCallsTheSubmitActionWithoutAnyArgument() throws {
        let runtime = try makeRuntime(state())
        try edit(runtime, " secret ")
        try tap(runtime, "next")
        XCTAssertEqual(calls, ["edit", "submit:0"])
    }

    func testThePasswordFieldIsASecretFieldWithoutAnyStateSlotOrBinding() throws {
        let runtime = try makeRuntime(state())
        let field = try XCTUnwrap(find(runtime, "password"))
        XCTAssertEqual(field.style.secretField, "authPassword.password")
        XCTAssertNil(field.style.binding)
        XCTAssertNil(field.style.onTap)
        XCTAssertNil(runtime.value(of: "password"))
        XCTAssertEqual(field.style.text, "")
        XCTAssertFalse(runtime.document.state.contains { $0.name == "password" })
    }

    func testLockedStepIgnoresNext() throws {
        let runtime = try makeRuntime(state(locked: true))
        XCTAssertTrue(try XCTUnwrap(find(runtime, "password")).style.disabled)
        XCTAssertTrue(try XCTUnwrap(find(runtime, "next")).style.disabled)
    }

    func testNativeFieldUsesTheHintAsItsPlaceholder() throws {
        let runtime = try makeRuntime(state(hint: "my cat"))
        XCTAssertEqual(try XCTUnwrap(find(runtime, "password")).style.placeholder, "my cat")
        let plain = try makeRuntime(state())
        XCTAssertEqual(try XCTUnwrap(find(plain, "password")).style.placeholder, "Login.New.Password.Placeholder")
    }

    func testRevealTogglesTheSecureField() throws {
        let runtime = try makeRuntime(state())
        XCTAssertTrue(try XCTUnwrap(find(runtime, "password")).style.secure)
        XCTAssertTrue(images(runtime).contains("icon.authEyeOff"))
        try tap(runtime, "reveal")
        XCTAssertFalse(try XCTUnwrap(find(runtime, "password")).style.secure)
        XCTAssertTrue(images(runtime).contains("icon.authEyeOn"))
    }

    func testForgotLinkTurnsIntoReset() throws {
        let runtime = try makeRuntime(state())
        XCTAssertTrue(texts(runtime).contains("Login.PasswordForgot"))
        try tap(runtime, "forgot")
        update?(state(recoveryFailed: true))
        _ = runtime.flush()
        XCTAssertTrue(texts(runtime).contains("Login.ResetAccountText"))
        try tap(runtime, "forgot")
        XCTAssertEqual(calls, ["forgot", "forgot"])
    }

    func testEachNewErrorShakesThePasswordBox() throws {
        let runtime = try makeRuntime(state())
        update?(state(error: "invalidPassword", revision: 1))
        _ = runtime.flush()
        update?(state(error: "invalidPassword", revision: 1, recoveryFailed: true))
        _ = runtime.flush()
        XCTAssertEqual(calls, ["shake:passwordBox"])
        update?(state(error: "invalidPassword", revision: 2, recoveryFailed: true))
        _ = runtime.flush()
        XCTAssertEqual(calls, ["shake:passwordBox", "shake:passwordBox"])
        XCTAssertTrue(texts(runtime).contains("PASSWORD_HASH_INVALID"))
    }

    func testEveryErrorKindHasItsText() throws {
        let expected = ["invalidPassword": "PASSWORD_HASH_INVALID", "limitExceeded": "Login.FloodWait", "generic": "Login.Error.Undefined"]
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
