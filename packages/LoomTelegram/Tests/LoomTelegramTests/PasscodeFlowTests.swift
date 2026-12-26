import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class PasscodeFlowTests: XCTestCase {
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

    private final class Fixture {
        let runtime: LoomRuntime
        var recorded: [Call] { log.calls }
        private let log: Log

        private final class Log {
            var calls: [Call] = []
            var pending: [Call] = []
            var secrets: [String: String] = [:]
        }

        init(_ mode: String, walletProtection: Bool = false, interactive: Bool = true) throws {
            let log = Log()
            self.log = log
            let libraries = LoomTelegramLibraries.registry()
            for name in ["passcodeSettings.measure", "passcodeSettings.checkNew"] {
                libraries.implementAction(name) { args, _ in
                    log.calls.append(Call(name, args: args))
                    log.pending.append(Call(name, args: args))
                }
            }
            libraries.implementSource("motion.reduced") { _, _, update in
                update(.bool(false))
                return {}
            }
            libraries.implementSource("passcodeSettings.state") { _, _, update in
                update(.record(["walletProtection": .record(["enabled": .bool(walletProtection)])]))
                return {}
            }
            for name in ["passcodeSettings.verifyCurrent", "passcodeSettings.apply", "ui.focus", "ui.shake", "ui.confirmOption", "ui.info", "ui.done"] {
                libraries.implementAction(name) { args, _ in log.calls.append(Call(name, args: args)) }
            }
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let source = try String(contentsOf: root.appendingPathComponent("FeatureScreensUI/Sources/FeatureScreensUI/Loom/settings.passcode.loom"), encoding: .utf8)
            let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
            XCTAssertEqual(document.meta["done"], .string("Navigation.Done"))
            runtime = LoomRuntime(document: document, environment: DefaultEnvironment(strings: ["PasscodeController.Cooldown_other": "Try in %1$d seconds"]), initialState: ["mode": .string(mode), "interactive": .bool(interactive)], libraries: libraries, trust: .app)
            runtime.activateSources()
            event("appear")
        }

        func field(_ id: String) -> Element? {
            var result: Element?
            runtime.root.forEachDescendant { element in
                if element.kind == .textField && element.style.id == id { result = element }
            }
            return result
        }

        func texts() -> [String] {
            var result: [String] = []
            runtime.root.forEachDescendant { element in
                if element.kind == .text { result.append(element.style.text) }
            }
            return result
        }

        func edit(_ id: String, _ value: String) throws {
            let field = try XCTUnwrap(field(id))
            XCTAssertTrue(field.style.secure)
            XCTAssertEqual(field.style.limit, 0)
            XCTAssertEqual(field.style.secretField, "passcode.\(id)")
            XCTAssertNil(field.style.binding)
            log.secrets[id] = value
            runtime.perform(action: try XCTUnwrap(field.style.onChange), on: field, arguments: [.record(["kind": .string("type"), "length": .int(value.count)])])
            _ = runtime.flush()
            settle()
        }

        func settle() {
            while !log.pending.isEmpty {
                let call = log.pending.removeFirst()
                let code = log.secrets["new"] ?? ""
                let again = log.secrets["again"] ?? ""
                if call.name == "passcodeSettings.measure" {
                    event("measured", .int(code.isEmpty ? 0 : 1))
                } else {
                    event(call.args[0].text, .bool(code.isEmpty), .bool(again.isEmpty), .bool(code != again), .bool(code == "reserved"), call.args[1])
                }
            }
        }

        func submit(_ id: String) throws {
            let field = try XCTUnwrap(field(id))
            runtime.perform(action: try XCTUnwrap(field.style.onTap), on: field)
            _ = runtime.flush()
        }

        func event(_ name: String, _ args: Value...) {
            XCTAssertTrue(runtime.handle(name, args))
            _ = runtime.flush()
            settle()
        }

        func clearCalls() { log.calls.removeAll() }
    }

    func testLongPasscodesShowTheRemainingCharacterCount() throws {
        let fixture = try Fixture("change")
        for id in ["current", "new", "again"] {
            try fixture.edit(id, String(repeating: "a", count: 169))
            XCTAssertFalse(fixture.texts().contains("86"))
            try fixture.edit(id, String(repeating: "a", count: 170))
            XCTAssertTrue(fixture.texts().contains("85"))
            try fixture.edit(id, String(repeating: "a", count: 255))
            XCTAssertFalse(fixture.texts().contains("0"))
            try fixture.edit(id, String(repeating: "a", count: 256))
            XCTAssertTrue(fixture.texts().contains("-1"))
            try fixture.edit(id, "")
        }
    }

    func testInstallValidatesBothInputsAndClosesOnce() throws {
        let fixture = try Fixture("install")
        XCTAssertNil(fixture.field("current"))
        XCTAssertEqual(fixture.runtime.value(of: "bar"), .record(["hidden": .bool(false), "enabled": .bool(true), "loading": .bool(false)]))
        fixture.event("done")
        XCTAssertEqual(fixture.recorded, [Call("passcodeSettings.checkNew", .string("checked"), .bool(false)), Call("ui.focus", .string("new")), Call("ui.shake", .string("new")), Call("ui.shake", .string("again"))])

        try fixture.edit("new", "code")
        try fixture.edit("again", "other")
        XCTAssertEqual(fixture.runtime.value(of: "level"), .int(1))
        fixture.clearCalls()
        try fixture.submit("again")
        XCTAssertTrue(fixture.recorded.isEmpty)
        fixture.event("done")
        XCTAssertEqual(fixture.recorded, [Call("passcodeSettings.checkNew", .string("checked"), .bool(false)), Call("ui.shake", .string("new")), Call("ui.shake", .string("again"))])
        XCTAssertEqual(fixture.runtime.value(of: "repeatError"), .string("PasscodeController.Error.Different"))

        try fixture.edit("new", "reserved")
        try fixture.edit("again", "reserved")
        fixture.clearCalls()
        fixture.event("done")
        XCTAssertEqual(fixture.recorded, [Call("passcodeSettings.checkNew", .string("checked"), .bool(false)), Call("ui.shake", .string("new"))])
        XCTAssertEqual(fixture.runtime.value(of: "newError"), .string("PasscodeController.Error.Current"))

        try fixture.edit("new", "replacement")
        try fixture.edit("again", "replacement")
        fixture.clearCalls()
        fixture.event("done")
        fixture.event("done")
        XCTAssertEqual(fixture.recorded, [Call("passcodeSettings.checkNew", .string("checked"), .bool(false)), Call("passcodeSettings.apply", .string("applied"), .bool(false))])
        fixture.event("applied", .string("saved"), .int(0))
        XCTAssertEqual(fixture.recorded.last?.name, "ui.done")
        XCTAssertEqual(fixture.runtime.value(of: "bar"), .record(["hidden": .bool(false), "enabled": .bool(false), "loading": .bool(true)]))
        XCTAssertEqual(fixture.runtime.value(of: "newError"), .string(""))
    }

    func testAnEditBetweenTheCheckAndItsReplyDiscardsTheReply() throws {
        let fixture = try Fixture("install")
        try fixture.edit("new", "a")
        try fixture.edit("again", "a")
        fixture.clearCalls()
        XCTAssertTrue(fixture.runtime.handle("done", []))
        XCTAssertEqual(fixture.runtime.value(of: "bar"), .record(["hidden": .bool(false), "enabled": .bool(false), "loading": .bool(true)]))
        try fixture.edit("new", "b")
        XCTAssertEqual(fixture.runtime.value(of: "bar"), .record(["hidden": .bool(false), "enabled": .bool(true), "loading": .bool(false)]))
        XCTAssertFalse(fixture.recorded.contains { $0.name == "passcodeSettings.apply" })
    }

    func testChangeChecksCurrentFirstAndIgnoresAStaleVerification() throws {
        let fixture = try Fixture("change")
        try fixture.edit("current", "wrong")
        try fixture.edit("new", "next")
        try fixture.edit("again", "different")
        fixture.clearCalls()
        fixture.event("done")
        XCTAssertEqual(fixture.recorded, [Call("passcodeSettings.verifyCurrent", .string("verified"))])
        fixture.event("verified", .bool(false))
        XCTAssertEqual(fixture.runtime.value(of: "currentError"), .string("PasscodeController.Error.Current"))
        XCTAssertEqual(fixture.runtime.value(of: "repeatError"), .string(""))
        XCTAssertEqual(Array(fixture.recorded.suffix(2)), [Call("ui.focus", .string("current")), Call("ui.shake", .string("current"))])

        try fixture.edit("current", "right")
        fixture.event("done")
        try fixture.edit("again", "next")
        fixture.clearCalls()
        fixture.event("verified", .bool(true))
        XCTAssertTrue(fixture.recorded.isEmpty)
        XCTAssertEqual(fixture.runtime.value(of: "bar"), .record(["hidden": .bool(false), "enabled": .bool(true), "loading": .bool(false)]))
        fixture.event("done")
        fixture.event("verified", .bool(true))
        XCTAssertEqual(fixture.recorded.last, Call("passcodeSettings.apply", .string("applied"), .bool(false)))
        fixture.event("applied", .string("saved"), .int(0))
        XCTAssertEqual(fixture.recorded.last?.name, "ui.done")
    }

    func testDisableShowsTheWalletWarningAndSupportsRetryingAfterCooldown() throws {
        let fixture = try Fixture("disable", walletProtection: true)
        XCTAssertNil(fixture.field("new"))
        XCTAssertTrue(fixture.texts().contains("PasscodeController.WalletDisableWarning"))
        try fixture.edit("current", "code")
        fixture.event("done")
        fixture.event("verified", .bool(true))
        fixture.event("applied", .string("cooldown"), .int(20))
        XCTAssertEqual(fixture.runtime.value(of: "currentError"), .string("Try in 20 seconds"))
        XCTAssertEqual(fixture.recorded.last, Call("ui.shake", .string("current")))
        try fixture.edit("current", "retry")
        XCTAssertEqual(fixture.runtime.value(of: "currentError"), .string(""))
        fixture.event("done")
        fixture.event("verified", .bool(true))
        fixture.event("applied", .string("saved"), .int(0))
        XCTAssertEqual(fixture.recorded.last?.name, "ui.done")
    }

    func testWalletResetRequiresAcknowledgementForTheUneditedAttempt() throws {
        for mode in ["walletProtection", "walletBiometrics"] {
            let fixture = try Fixture(mode)
            XCTAssertNil(fixture.field("again"))
            XCTAssertTrue(fixture.texts().contains("PasscodeController.WalletProtectionInfo"))
            try fixture.edit("current", "code")

            func reportMismatch() {
                fixture.event("done")
                fixture.event("verified", .bool(true))
                fixture.event("applied", .string("differentWalletPasscode"), .int(0))
                XCTAssertEqual(fixture.recorded.last?.name, "ui.confirmOption")
                XCTAssertEqual(fixture.recorded.last?.args.first, .string("resetAcknowledged"))
                XCTAssertEqual(fixture.recorded.last?.args[3], .string("Passcode.Controllers.WalletResetAcknowledgement"))
            }

            reportMismatch()
            fixture.clearCalls()
            fixture.event("resetAcknowledged", .bool(false))
            XCTAssertTrue(fixture.recorded.isEmpty)
            XCTAssertEqual(fixture.runtime.value(of: "bar"), .record(["hidden": .bool(false), "enabled": .bool(true), "loading": .bool(false)]))

            reportMismatch()
            try fixture.edit("current", "corrected")
            fixture.clearCalls()
            fixture.event("resetAcknowledged", .bool(true))
            XCTAssertTrue(fixture.recorded.isEmpty)

            reportMismatch()
            fixture.event("resetAcknowledged", .bool(true))
            XCTAssertEqual(fixture.recorded.last, Call("passcodeSettings.apply", .string("applied"), .bool(true)))
            fixture.event("applied", .string("saved"), .int(0))
            XCTAssertEqual(fixture.recorded.last?.name, "ui.done")
            XCTAssertEqual(fixture.runtime.value(of: "resetReason"), .string(""))
        }
    }

    func testInstallHandlesWalletProtectionFailureAfterThePasscodeWasSaved() throws {
        let fixture = try Fixture("install")
        try fixture.edit("new", "code")
        try fixture.edit("again", "code")
        fixture.event("done")
        fixture.event("applied", .string("installedWithoutWalletProtection"), .int(0))
        XCTAssertEqual(Array(fixture.recorded.suffix(2)), [Call("ui.info", .string("PasscodeController.WalletProtectionFailed")), Call("ui.done")])
    }

    func testWideFormCentersTheLegacyCardWidth() throws {
        let fixture = try Fixture("change")
        LayoutEngine(measurer: FixedMeasurer()).layout(fixture.runtime.root, in: CGSize(width: 881, height: 600))
        for id in ["current", "new", "again"] {
            let field = try XCTUnwrap(fixture.field(id))
            var left = field.frame.minX
            var parent = field.layoutParent
            while let element = parent {
                left += element.frame.minX
                parent = element.layoutParent
            }
            XCTAssertEqual(left, 154.5)
            XCTAssertEqual(field.frame.width, 600 - 14 * 2 - 20)
        }
    }

    func testStrengthLabHasNoSaveAction() throws {
        let fixture = try Fixture("install", interactive: false)
        try fixture.edit("new", "code")
        fixture.clearCalls()
        fixture.event("done")
        XCTAssertEqual(fixture.runtime.value(of: "bar"), .record(["hidden": .bool(true), "enabled": .bool(true), "loading": .bool(false)]))
        XCTAssertTrue(fixture.recorded.isEmpty)
    }
}
