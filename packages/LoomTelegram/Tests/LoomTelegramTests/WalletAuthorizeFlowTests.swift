import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

// Legacy behaviour (S-281):
// - presentWalletAuthorization shows one prompt at a time; a second request while one is open completes false at once
// - Completion runs exactly once: true when authorized, false on the close button, Escape, the returned dismiss closure or deinit
// - walletModalProgress shows its progress only while no passcode prompt is open
// - Next, Return and the field's submit check the passcode; an empty passcode shakes the field and checks nothing
// - A check is ignored while one is running or during a cooldown; Next, Touch ID and the field are disabled meanwhile
// - verify(passcode) result authorized finishes true and closes the prompt
// - invalidCode clears the field, restores the description and shakes the field
// - cooldown(seconds) clears the field and counts the seconds down in red, blocking checks and Touch ID until it ends
// - unavailable after a passcode check clears the field and shows Verify Failed in red; after Touch ID it is silent
// - cancelled only unlocks the prompt; after any non-authorized result the field takes focus again
// - With biometrics, a Touch ID button sits in the field and Touch ID is asked once when the window is key and the app active
// - Touch ID results are handled like passcode results, silently for unavailable

final class WalletAuthorizeFlowTests: XCTestCase {
    private struct Call: Equatable {
        let name: String
        let args: [Value]

        init(_ name: String, _ args: Value...) {
            self.name = name
            self.args = args
        }

        init(_ name: String, args: [Value]) {
            self.name = name
            self.args = args
        }
    }

    private final class Log {
        var calls: [Call] = []
        var tick: ((Value) -> Void)?
    }

    private final class Fixture {
        let runtime: LoomRuntime
        private let log: Log
        var recorded: [Call] { log.calls }

        init(touchId: Bool = false) throws {
            let log = Log()
            self.log = log
            let libraries = LoomTelegramLibraries.registry()
            for name in ["walletAuthorize.verify", "walletAuthorize.clear", "walletAuthorize.biometrics", "walletAuthorize.whenActive", "ui.shake", "ui.focus", "ui.done"] {
                libraries.implementAction(name) { args, _ in log.calls.append(Call(name, args: args)) }
            }
            libraries.implementSource("time.tick") { args, call, update in
                if call.previous?[2] != args[2] { update(.int(0)) }
                log.tick = args[3].isTruthy ? update : nil
                return { log.tick = nil }
            }
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let source = try String(contentsOf: root.appendingPathComponent("WalletUI/Sources/WalletUI/Loom/wallet.authorize.loom"), encoding: .utf8)
            let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
            XCTAssertEqual(document.meta["size"], .string("fixed"))
            XCTAssertEqual(document.meta["header"], .bool(false))
            XCTAssertEqual(document.meta["priority"], .string("supreme"))
            XCTAssertEqual(document.meta["border"], .bool(true))
            XCTAssertEqual(document.meta["returnKey"], .string("check"))
            runtime = LoomRuntime(document: document, environment: DefaultEnvironment(strings: ["Wallet.AuthorizeController.TooManyAttempts_other": "Wait %1$d seconds"]), initialState: ["touchId": .bool(touchId)], libraries: libraries, trust: .app)
            runtime.activateSources()
            event("appear")
        }

        func element(_ id: String) -> Element? {
            var result: Element?
            runtime.root.forEachDescendant { element in
                if result == nil && element.style.id == id { result = element }
            }
            return result
        }

        func field() throws -> Element {
            let field = try XCTUnwrap(element("passcode"))
            XCTAssertEqual(field.kind, .textField)
            XCTAssertTrue(field.style.secure)
            XCTAssertEqual(field.style.secretField, "walletAuthorize.passcode")
            XCTAssertNil(field.style.binding)
            XCTAssertEqual(field.style.background, .rgba(0))
            return field
        }

        func type(_ text: String) throws {
            let input = try field()
            runtime.perform(action: try XCTUnwrap(input.style.onChange), on: input, arguments: [.record(["kind": .string("type"), "length": .int(text.utf16.count)])])
            _ = runtime.flush()
        }

        func tap(_ id: String) throws {
            let element = try XCTUnwrap(element(id))
            runtime.perform(action: try XCTUnwrap(element.style.onTap), on: element)
            _ = runtime.flush()
        }

        func event(_ name: String, _ args: Value...) {
            XCTAssertTrue(runtime.handle(name, args))
            _ = runtime.flush()
        }

        func tick(_ value: Int) {
            log.tick?(.int(value))
            _ = runtime.flush()
        }

        var ticking: Bool { log.tick != nil }

        var description: String? { element("description")?.style.text }

        func clear() { log.calls.removeAll() }
    }

    func testPasscodeNeverEntersState() throws {
        let fixture = try Fixture()
        XCTAssertFalse(fixture.runtime.document.state.contains { $0.name == "passcode" })
        try fixture.type("1234")
        XCTAssertEqual(fixture.runtime.value(of: "valueLength"), .int(4))
        fixture.clear()
        fixture.event("check")
        XCTAssertEqual(fixture.recorded, [Call("walletAuthorize.verify", .string("verified"))])
    }

    func testEmptyPasscodeShakesWithoutChecking() throws {
        let fixture = try Fixture()
        XCTAssertNotNil(fixture.element("next"))
        XCTAssertNil(fixture.element("useTouchId"))
        XCTAssertEqual(fixture.description, "Wallet.AuthorizeController.Description")
        XCTAssertTrue(fixture.recorded.isEmpty)
        try fixture.tap("passcode")
        fixture.event("check")
        try fixture.tap("next")
        XCTAssertEqual(fixture.recorded, Array(repeating: Call("ui.shake", .string("passcode")), count: 3))
    }

    func testInvalidCodeClearsAndShakesThenAuthorizedCloses() throws {
        let fixture = try Fixture()
        try fixture.type("1234")
        try fixture.tap("passcode")
        XCTAssertEqual(fixture.recorded, [Call("walletAuthorize.verify", .string("verified"))])
        XCTAssertEqual(fixture.runtime.value(of: "checking"), .bool(true))
        try fixture.tap("next")
        XCTAssertEqual(fixture.recorded.count, 1)

        fixture.clear()
        fixture.event("verified", .string("invalidCode"), .int(0))
        XCTAssertEqual(fixture.recorded, [Call("walletAuthorize.clear"), Call("ui.shake", .string("passcode")), Call("ui.focus", .string("passcode"))])
        XCTAssertEqual(fixture.runtime.value(of: "valueLength"), .int(0))
        XCTAssertEqual(fixture.runtime.value(of: "checking"), .bool(false))

        try fixture.type("4321")
        fixture.clear()
        fixture.event("check")
        fixture.event("verified", .string("authorized"), .int(0))
        XCTAssertEqual(fixture.recorded, [Call("walletAuthorize.verify", .string("verified")), Call("ui.done", .bool(true))])
    }

    func testEmptyResultShakesAndFocusesWithoutClearing() throws {
        let fixture = try Fixture()
        try fixture.type("1234")
        fixture.event("check")
        XCTAssertEqual(fixture.runtime.value(of: "checking"), .bool(true))
        fixture.clear()
        fixture.event("verified", .string("empty"), .int(0))
        XCTAssertEqual(fixture.recorded, [Call("ui.shake", .string("passcode")), Call("ui.focus", .string("passcode"))])
        XCTAssertEqual(fixture.runtime.value(of: "checking"), .bool(false))
        XCTAssertEqual(fixture.runtime.value(of: "valueLength"), .int(0))
    }

    func testCooldownCountsDownAndBlocksChecks() throws {
        let fixture = try Fixture()
        XCTAssertFalse(fixture.ticking)
        try fixture.type("1111")
        fixture.event("check")
        fixture.event("verified", .string("cooldown"), .int(3))
        XCTAssertTrue(fixture.ticking)
        XCTAssertEqual(fixture.description, "Wait 3 seconds")
        XCTAssertEqual(fixture.runtime.value(of: "valueLength"), .int(0))

        try fixture.type("2222")
        fixture.clear()
        fixture.event("check")
        XCTAssertTrue(fixture.recorded.isEmpty)

        fixture.tick(1)
        XCTAssertEqual(fixture.description, "Wait 2 seconds")
        fixture.tick(3)
        XCTAssertEqual(fixture.description, "Wallet.AuthorizeController.Description")
        XCTAssertEqual(fixture.recorded, [Call("ui.focus", .string("passcode"))])
        fixture.clear()
        fixture.event("check")
        XCTAssertEqual(fixture.recorded, [Call("walletAuthorize.verify", .string("verified"))])
    }

    func testUnavailableShowsTheFailureUntilTheNextResult() throws {
        let fixture = try Fixture()
        try fixture.type("1234")
        fixture.event("check")
        fixture.event("verified", .string("unavailable"), .int(0))
        XCTAssertEqual(fixture.description, "Wallet.AuthorizeController.VerifyFailed")
        XCTAssertEqual(fixture.element("description")?.style.foreground, .token("red"))
        XCTAssertEqual(fixture.runtime.value(of: "valueLength"), .int(0))

        try fixture.type("1234")
        fixture.event("check")
        fixture.event("verified", .string("invalidCode"), .int(0))
        XCTAssertEqual(fixture.description, "Wallet.AuthorizeController.Description")
        XCTAssertEqual(fixture.element("description")?.style.foreground, .token("secondary"))
    }

    func testTouchIdAsksOnceActiveAndIgnoresSilentFailures() throws {
        let fixture = try Fixture(touchId: true)
        XCTAssertNotNil(fixture.element("useTouchId"))
        XCTAssertNotNil(fixture.element("next"))
        XCTAssertEqual(fixture.recorded, [Call("walletAuthorize.whenActive", .string("active"))])

        fixture.clear()
        fixture.event("active")
        XCTAssertEqual(fixture.recorded, [Call("walletAuthorize.biometrics", .string("biometricsVerified"))])
        try fixture.tap("useTouchId")
        XCTAssertEqual(fixture.recorded.count, 1)

        fixture.clear()
        fixture.event("biometricsVerified", .string("unavailable"), .int(0))
        XCTAssertEqual(fixture.description, "Wallet.AuthorizeController.Description")
        XCTAssertEqual(fixture.recorded, [Call("ui.focus", .string("passcode"))])

        fixture.clear()
        try fixture.tap("useTouchId")
        fixture.event("biometricsVerified", .string("authorized"), .int(0))
        XCTAssertEqual(fixture.recorded, [Call("walletAuthorize.biometrics", .string("biometricsVerified")), Call("ui.done", .bool(true))])
    }

    func testLockedPromptDisablesButtonsAndCancelledOnlyUnlocks() throws {
        let fixture = try Fixture(touchId: true)
        fixture.clear()
        try fixture.type("1234")
        fixture.event("check")
        XCTAssertEqual(fixture.element("next")?.style.disabled, true)
        XCTAssertEqual(fixture.element("passcode")?.style.disabled, true)
        XCTAssertEqual(fixture.element("useTouchId")?.style.disabled, true)
        fixture.clear()
        fixture.event("useTouchId")
        XCTAssertTrue(fixture.recorded.isEmpty)

        fixture.event("verified", .string("cancelled"), .int(0))
        XCTAssertEqual(fixture.recorded, [Call("ui.focus", .string("passcode"))])
        XCTAssertEqual(fixture.runtime.value(of: "checking"), .bool(false))
        XCTAssertEqual(fixture.runtime.value(of: "valueLength"), .int(4))
        XCTAssertEqual(fixture.description, "Wallet.AuthorizeController.Description")
        XCTAssertEqual(fixture.element("next")?.style.disabled, false)
        XCTAssertEqual(fixture.element("passcode")?.style.disabled, false)
        XCTAssertEqual(fixture.element("useTouchId")?.style.disabled, false)

        fixture.event("biometricsVerified", .string("cooldown"), .int(2))
        XCTAssertEqual(fixture.description, "Wait 2 seconds")
        XCTAssertEqual(fixture.element("description")?.style.foreground, .token("red"))
        XCTAssertEqual(fixture.element("useTouchId")?.style.disabled, true)
        XCTAssertEqual(fixture.element("passcode")?.style.disabled, true)
        fixture.clear()
        fixture.event("useTouchId")
        try fixture.type("5678")
        fixture.event("check")
        XCTAssertTrue(fixture.recorded.isEmpty)
    }

    func testCloseButtonFinishesWithoutAuthorization() throws {
        let fixture = try Fixture()
        try fixture.tap("close")
        XCTAssertEqual(fixture.recorded, [Call("ui.done", .bool(false))])
    }
}
