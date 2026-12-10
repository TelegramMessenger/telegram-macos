import XCTest
@testable import LoomCore
import LoomCompiler
import LoomTelegram

final class AuthTokenFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "the QR code encodes tg://login?token=<base64url of the token>",
        "while there is no token: the qrcode_matrix animation with a progress ring; once it arrives the QR code fades in (at least 3 s after loading began)",
        "Log in by phone number (Login.QR.Cancel) calls cancel: authQr.cancel()",
        "Log in with Passkey shows when available and calls loginWithPasskey: authQr.passkey()",
        "title Login.QR.Title and the three numbered help rows",
        "server calls (token export and refresh, the passkey login) stay in AuthController's unchanged closures",
    ]

    private var calls: [String] = []
    private var update: ((Value) -> Void)?

    private func state(loading: Bool = true, passkey: Bool = false, cycle: Int = 1, loadingElapsed: Double? = nil) -> Value {
        .record([
            "ready": .bool(true),
            "token": loading ? .null : .string("abc/+="),
            "loadingCycle": .int(cycle),
            "loadingElapsed": loadingElapsed.map(Value.double) ?? .null,
            "passkeyAvailable": .bool(passkey),
        ])
    }

    private func makeRuntime(_ initial: Value, clock: ((LoomTimerKind, Double, @escaping () -> Void) -> (() -> Void)?)? = nil) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("AuthUI/Sources/AuthUI/Loom/auth.qr.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("authQr.state") { [unowned self] _, _, update in
            self.update = update
            update(initial)
            return {}
        }
        libraries.implementAction("authQr.cancel") { [unowned self] _, _ in self.calls.append("cancel") }
        libraries.implementAction("authQr.passkey") { [unowned self] _, _ in self.calls.append("passkey") }
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.meta["analytics"], .string("auth.qr"))
        let runtime = LoomRuntime(document: doc, libraries: libraries, trust: .app)
        runtime.actionTimerClock = clock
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

    func testLoadingDrawsProgressSeparatelyFromTheQrImage() throws {
        let runtime = try makeRuntime(state())
        XCTAssertEqual(try XCTUnwrap(find(runtime, "qr-image")).style.image, "")
        XCTAssertNotNil(find(runtime, "qr-progress"))
        update?(state(loading: false))
        _ = runtime.flush()
        XCTAssertEqual(try XCTUnwrap(find(runtime, "qr-image")).style.image, "authQr:tg://login?token=abc_-=")
        XCTAssertNil(find(runtime, "qr-progress"))
        XCTAssertEqual(runtime.value(of: "revealed"), false)
    }

    func testNewCycleCancelsThePreviousRevealAndRetainsBothDelays() throws {
        var timers: [(delay: Double, fire: () -> Void)] = []
        var cancellations = 0
        let runtime = try makeRuntime(state(loading: false, loadingElapsed: 0.25)) { _, delay, fire in
            timers.append((delay, fire))
            return { cancellations += 1 }
        }
        XCTAssertEqual(timers.map(\.delay), [2.75])

        update?(state(cycle: 2))
        _ = runtime.flush()
        XCTAssertEqual(cancellations, 1)
        timers.first?.fire()
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "revealed"), false)
        XCTAssertNotNil(find(runtime, "qr-progress"))

        update?(state(loading: false, cycle: 2, loadingElapsed: 2.5))
        _ = runtime.flush()
        XCTAssertEqual(timers.map(\.delay), [2.75, 1])
        timers.last?.fire()
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "revealed"), true)
        XCTAssertEqual(timers.map(\.delay), [2.75, 1, 1.2])
        timers.last?.fire()
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "matrixVisible"), false)
    }

    func testCancelAndPasskey() throws {
        let runtime = try makeRuntime(state())
        XCTAssertTrue(try XCTUnwrap(find(runtime, "passkey")).style.disabled)
        try tap(runtime, "cancel")
        let passkey = try makeRuntime(state(passkey: true))
        try tap(passkey, "passkey")
        XCTAssertEqual(calls, ["cancel", "passkey"])
    }

    func testTitleAndHelp() throws {
        let all = texts(try makeRuntime(state()))
        for key in ["Login.QR.Title", "Login.QR1.Help1", "Login.QR2.Help2", "Login.QR1.Help3", "Login.QR.Cancel", "1", "2", "3"] {
            XCTAssertTrue(all.contains(key), key)
        }
    }
}
