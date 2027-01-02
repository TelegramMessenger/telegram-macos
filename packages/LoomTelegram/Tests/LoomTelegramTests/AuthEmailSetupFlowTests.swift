import XCTest
@testable import LoomCore
import LoomTelegram
#if !LOOM_PORTABLE
import LoomUI
#endif

final class AuthEmailSetupFlowTests: XCTestCase {
    private var calls: [String] = []

    private func state(locked: Bool = false, error: String = "", errorRevision: Int = 1) -> Value {
        .record(["ready": .bool(true), "locked": .bool(locked), "error": .string(error), "errorRevision": .int(error.isEmpty ? 0 : errorRevision)])
    }

    private func makeRuntime(_ initial: Value) throws -> LoomRustSession {
        let file = featureLoomFile("AuthUI/Sources/AuthUI/Loom/auth.emailsetup.loom")
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("auth.step") { args, _, update in
            XCTAssertEqual(args.first, .string("emailSetup")); update(initial); return {}
        }
        libraries.implementAction("auth.submitEmail") { [unowned self] args, _ in self.calls.append("submit:" + (args.first?.text ?? "")) }
        libraries.implementAction("auth.clearError") { [unowned self] args, _ in XCTAssertEqual(args.first, .string("emailSetup")); self.calls.append("edit") }
        libraries.implementAction("ui.shakeWhole") { [unowned self] args, _ in self.calls.append("shake:" + (args.first?.text ?? "")) }
        let doc = try Document(data: compileFeatureLoom(file, libraries: libraries).encoded())
        XCTAssertEqual(doc.meta["analytics"], .string("auth.email_setup"))
        XCTAssertEqual(doc.meta["ready"], .string("data"))
        XCTAssertEqual(doc.meta["acceptsFocus"], .bool(false))
        let runtime = LoomRustSession(document: doc, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func type(_ runtime: LoomRustSession, _ text: String) throws {
        let field = try XCTUnwrap(find(runtime, "email"))
        runtime.writeBinding(field, .string(text))
        _ = runtime.flush()
    }

    func testNextSendsTheTrimmedAddress() throws {
        let runtime = try makeRuntime(state())
        #if !LOOM_PORTABLE
        let layout = FixedMeasurer(text: TextSystem(theme: .light))
        #else
        let layout = FixedMeasurer()
        #endif
        layout.layout(runtime, in: CGSize(width: 380, height: 600))
        let field = try XCTUnwrap(find(runtime, "email"))
        XCTAssertEqual(field.frame, CGRect(x: 10, y: 10, width: 260, height: 18))
        XCTAssertEqual(field.style.placeholder, "AuthEmailSetup.Placeholder")
        try type(runtime, "  me@example.com ")
        XCTAssertEqual(field.style.text, "  me@example.com ")
        try tap(runtime, "next")
        XCTAssertEqual(calls, ["edit", "submit:me@example.com"])
    }
}
