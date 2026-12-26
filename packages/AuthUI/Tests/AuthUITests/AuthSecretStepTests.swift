#if !os(macOS)
import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
@_spi(LoomDesktop) import LoomUI
import XCTest
@testable import AuthUI

final class AuthSecretStepTests: XCTestCase {
    private final class Surface: LoomViewSurface, LoomSecretHolder {
        private final class Measurer: TextMeasurer {
            func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize { .zero }
            func imageSize(_ element: Element) -> CGSize { .zero }
        }

        let session: LoomLayoutSession
        var inputCaptureHint: String?
        private(set) var secretText = ""
        private(set) var names: [String] = []
        private var field: LoomSecretField?

        init(_ request: LoomViewSurfaceRequest) {
            session = LoomLayoutSession(document: request.document, state: request.state, measurer: Measurer(), environment: request.environment,
                                        libraries: request.context.libraries, trust: request.trust)
        }

        func wear(_ theme: LoomTheme) {}
        func bindSecretField(_ name: String, _ field: LoomSecretField) {
            names.append(name)
            self.field = field
            field.attach(self) { true }
        }
        func setSecretText(_ text: String) { secretText = text }
        func submitSecretText() { field?.onSubmit?(secretText) }
    }

    private typealias Secret = (text: () -> String, submit: () -> Void, clear: () -> Void, fill: (String, Bool) -> Void, isAttached: () -> Bool)

    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
        LoomView.makeSurface = { Surface($0) }
    }

    override func tearDown() {
        LoomView.makeSurface = nil
        super.tearDown()
    }

    private func open(_ step: String, onSubmit: @escaping (String) -> Void) throws -> (view: LoomView, surface: Surface, secret: Secret) {
        let host = AuthStepsHost(), libraries = LoomTelegramLibraries.registry()
        var secret: Secret?
        libraries.implementSource("auth.step") { _, call, update in
            secret = host.bindSecret(key: "auth." + step, call: call, onSubmit: onSubmit, onAttach: {})
            update(.record(["ready": .bool(true), "locked": .bool(false), "error": .null, "errorRevision": .int(0), "number": .string("15551234567"), "kind": .string("sms"), "length": .int(5), "hint": .string("")]))
            return {}
        }
        libraries.implementAction("auth.submitSecret") { _, _ in secret?.submit() }
        let source = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Sources/AuthUI/Loom/auth.\(step).loom").standardized, encoding: .utf8)
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.libraries = libraries
        let view = LoomView(document: document, context: context, frame: CGRect(x: 0, y: 0, width: 420, height: 600), trust: .app)
        let shown = expectation(description: "shown")
        DispatchQueue.main.async { shown.fulfill() }
        wait(for: [shown], timeout: 2)
        view.updateNow()
        return (view, try XCTUnwrap(view.surface as? Surface), try XCTUnwrap(secret))
    }

    private func state(_ view: LoomView) -> String { view.runtime.document.state.map { String(describing: view.runtime.value(of: $0.name)) }.joined() }

    func testACodeReachesTheSignInWithoutEnteringState() throws {
        var submitted: [String] = []
        let (view, surface, secret) = try open("code") { submitted.append($0) }
        XCTAssertEqual(Set(surface.names), ["auth.code"])
        XCTAssertEqual(view.element(id: "code")?.style.secretField, "auth.code")
        XCTAssertTrue(secret.isAttached())
        secret.fill("98765", true)
        XCTAssertEqual(submitted, ["98765"])
        XCTAssertFalse(state(view).contains("98765"))
        secret.clear()
        XCTAssertEqual(secret.text(), "")
    }

    func testNextSubmitsThePasswordOfTheField() throws {
        var submitted: [String] = []
        let (view, surface, secret) = try open("password") { submitted.append($0) }
        surface.setSecretText("hunter2")
        XCTAssertEqual(secret.text(), "hunter2")
        let next = try XCTUnwrap(view.element(id: "next"))
        view.runtime.perform(action: try XCTUnwrap(next.style.onTap), on: next)
        XCTAssertEqual(submitted, ["hunter2"])
        XCTAssertFalse(state(view).contains("hunter2"))
    }
}
#endif
