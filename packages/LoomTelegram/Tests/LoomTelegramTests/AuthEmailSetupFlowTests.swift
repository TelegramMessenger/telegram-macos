import XCTest
@testable import LoomCore
import LoomCompiler
import LoomTelegram
import LoomUI

final class AuthEmailSetupFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "Next or Return with a trimmed address that is not empty and contains @ calls takeNext(trimmed): authEmailSetup.submit",
        "Next or Return with any other text shakes the field",
        "locked: Next and Return do nothing and Next is grey and inactive",
        "every edit calls takeError: authEmailSetup.edit()",
        "error limitExceeded / invalidEmail / emailNotAllowed / codeExpired / generic or timeout: Login.FloodWait / AuthEmailSetup.ErrorInvalidEmail / AuthEmailSetup.ErrorEmailNotAllowed / PHONE_CODE_EXPIRED / UnknownError, and the field shakes",
        "no error: the error label fades out",
        "the placeholder AuthEmailSetup.Placeholder shows while the field is empty",
        "the server call (sendLoginEmailCode) stays in AuthController's unchanged closure",
    ]

    private var calls: [String] = []
    private var update: ((Value) -> Void)?

    private func state(locked: Bool = false, error: String = "", errorRevision: Int = 1) -> Value {
        .record(["ready": .bool(true), "locked": .bool(locked), "error": .string(error), "errorRevision": .int(error.isEmpty ? 0 : errorRevision)])
    }

    private func makeRuntime(_ initial: Value) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("AuthUI/Sources/AuthUI/Loom/auth.emailsetup.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("auth.step") { [unowned self] args, _, update in
            XCTAssertEqual(args.first, .string("emailSetup")); self.update = update; update(initial); return {}
        }
        libraries.implementAction("auth.submitEmail") { [unowned self] args, _ in self.calls.append("submit:" + (args.first?.text ?? "")) }
        libraries.implementAction("auth.clearError") { [unowned self] args, _ in XCTAssertEqual(args.first, .string("emailSetup")); self.calls.append("edit") }
        libraries.implementAction("ui.shakeWhole") { [unowned self] args, _ in self.calls.append("shake:" + (args.first?.text ?? "")) }
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.meta["analytics"], .string("auth.email_setup"))
        XCTAssertEqual(doc.meta["ready"], .string("data"))
        XCTAssertEqual(doc.meta["acceptsFocus"], .bool(false))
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

    private func type(_ runtime: LoomRuntime, _ text: String) throws {
        let field = try XCTUnwrap(find(runtime, "email"))
        runtime.writeBinding(field, .string(text))
        _ = runtime.flush()
    }

    func testNextSendsTheTrimmedAddress() throws {
        let runtime = try makeRuntime(state())
        LayoutEngine(measurer: TextSystem(theme: .light)).layout(runtime.root, in: CGSize(width: 380, height: 600))
        let field = try XCTUnwrap(find(runtime, "email"))
        XCTAssertEqual(field.frame, CGRect(x: 10, y: 10, width: 260, height: 18))
        XCTAssertEqual(field.style.placeholder, "AuthEmailSetup.Placeholder")
        try type(runtime, "  me@example.com ")
        XCTAssertEqual(field.style.text, "  me@example.com ")
        try tap(runtime, "next")
        XCTAssertEqual(calls, ["edit", "submit:me@example.com"])
    }

    func testReturnInTheFieldSubmitsToo() throws {
        let runtime = try makeRuntime(state())
        try type(runtime, "me@example.com")
        XCTAssertTrue(runtime.handle("fieldKey", [.string("return"), .string("email"), .bool(false)]))
        _ = runtime.flush()
        XCTAssertEqual(calls, ["edit", "submit:me@example.com"])
    }

    func testAnAddressWithoutAtShakes() throws {
        let runtime = try makeRuntime(state())
        try tap(runtime, "next")
        try type(runtime, "example.com")
        try tap(runtime, "next")
        XCTAssertEqual(calls, ["shake:emailBox", "edit", "shake:emailBox"])
    }

    func testLockedStepIgnoresNext() throws {
        let runtime = try makeRuntime(state())
        try type(runtime, "me@example.com")
        update?(state(locked: true))
        _ = runtime.flush()
        XCTAssertTrue(try XCTUnwrap(find(runtime, "email")).style.disabled)
        try tap(runtime, "next")
        XCTAssertTrue(runtime.handle("fieldKey", [.string("return"), .string("email"), .bool(false)]))
        _ = runtime.flush()
        XCTAssertEqual(calls, ["edit"])
    }

    func testEachErrorUpdateShakesAndItsTextStaysWhileItFades() throws {
        let runtime = try makeRuntime(state())
        update?(state(error: "invalidEmail"))
        _ = runtime.flush()
        update?(state(locked: true, error: "invalidEmail", errorRevision: 2))
        _ = runtime.flush()
        XCTAssertEqual(calls, ["shake:emailBox", "shake:emailBox"])
        XCTAssertTrue(texts(runtime).contains("AuthEmailSetup.ErrorInvalidEmail"))
        update?(state())
        _ = runtime.flush()
        XCTAssertTrue(texts(runtime).contains("AuthEmailSetup.ErrorInvalidEmail"))
        update?(state(error: "limitExceeded", errorRevision: 3))
        _ = runtime.flush()
        XCTAssertEqual(calls, ["shake:emailBox", "shake:emailBox", "shake:emailBox"])
        XCTAssertTrue(texts(runtime).contains("Login.FloodWait"))
    }

    func testEveryErrorKindHasItsText() throws {
        let expected = [
            "limitExceeded": "Login.FloodWait",
            "invalidEmail": "AuthEmailSetup.ErrorInvalidEmail",
            "emailNotAllowed": "AuthEmailSetup.ErrorEmailNotAllowed",
            "codeExpired": "PHONE_CODE_EXPIRED",
            "generic": "UnknownError",
            "timeout": "UnknownError",
        ]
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
