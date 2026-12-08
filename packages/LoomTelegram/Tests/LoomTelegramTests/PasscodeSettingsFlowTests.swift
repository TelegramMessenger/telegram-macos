import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class PasscodeSettingsFlowTests: XCTestCase {
    private func source() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("PasscodeUI/Sources/PasscodeUI/Loom/settings.passcode_settings.loom"), encoding: .utf8)
    }

    private func elements(_ runtime: LoomRuntime, _ match: (Element) -> Bool) -> [Element] {
        _ = runtime.flush()
        var out: [Element] = []
        func visit(_ e: Element) { if match(e) { out.append(e) }; e.children.forEach(visit) }
        visit(runtime.root)
        return out
    }

    private func ids(_ runtime: LoomRuntime) -> [String] {
        elements(runtime, { !$0.style.id.isEmpty }).map { $0.style.id }
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let row = try XCTUnwrap(elements(runtime, { $0.style.id == id }).first, id)
        runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
    }

    private static func state(has: Bool, timeout: Int? = nil, biometric: Bool = true, wallet: Bool = false, protection: Bool = false) -> Value {
        .record([
            "ready": .bool(true),
            "hasPasscode": .bool(has),
            "timeout": timeout.map(Value.int) ?? .null,
            "biometric": .bool(biometric),
            "useTouchId": .bool(false),
            "walletAvailable": .bool(wallet),
            "walletProtection": .record(["enabled": .bool(protection), "biometricsEnabled": .bool(false)]),
            "walletBiometricsAvailable": .bool(true),
        ])
    }

    private final class Harness {
        var calls: [String] = []
        var push: ((Value) -> Void)?
        var menu: ((Value) -> Void)?
        var menuTitles: [String] = []
        let libraries = LoomTelegramLibraries.registry()

        init() {
            libraries.implementSource("passcodeSettings.state") { [unowned self] _, _, update in
                self.push = update
                return { self.push = nil }
            }
            for name in ["open", "setTimeout", "setTouchId"] {
                libraries.implementAction("passcodeSettings." + name) { [unowned self] args, _ in
                    self.calls.append(([name] + args.map { $0.text }).joined(separator: " "))
                }
            }
            libraries.implementAction("ui.menu") { [unowned self] args, call in
                self.menuTitles = (args[1].asList ?? []).map { item -> String in
                    if case let .record(r) = item { return r["title"]?.text ?? "" }
                    return ""
                }
                self.menu = { value in call.send(args[0].text, [value]) }
            }
        }
    }

    private func runtime(_ h: Harness) throws -> LoomRuntime {
        let doc = try Document(data: LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: h.libraries, trust: .app).encoded())
        let runtime = LoomRuntime(document: doc, initialState: [:], libraries: h.libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func pump(_ runtime: LoomRuntime) {
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        _ = runtime.flush()
    }

    func testCompilesOnlyForApps() throws {
        XCTAssertThrowsError(try LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .user))
    }

    func testNoPasscodeOffersTurnOn() throws {
        let h = Harness()
        let runtime = try runtime(h)
        h.push?(Self.state(has: false))
        XCTAssertEqual(ids(runtime), ["turnOn"])
        try tap(runtime, "turnOn")
        pump(runtime)
        XCTAssertEqual(h.calls, ["open install"])
    }

    func testPasscodeRowsAndAutoLockMenu() throws {
        let h = Harness()
        let runtime = try runtime(h)
        h.push?(Self.state(has: true, timeout: 3600))
        XCTAssertEqual(ids(runtime), ["turnOff", "change", "autoLock", "touchId"])
        XCTAssertTrue(elements(runtime, { $0.kind == .text }).map { $0.style.text }.contains("Passcode.AutoLock.IfAway"))
        try tap(runtime, "turnOff")
        try tap(runtime, "change")
        try tap(runtime, "touchId")
        try tap(runtime, "autoLock")
        pump(runtime)
        XCTAssertEqual(h.calls, ["open disable", "open change", "setTouchId true"])
        XCTAssertEqual(h.menuTitles.count, 5)
        try XCTUnwrap(h.menu)(.int(300))
        pump(runtime)
        XCTAssertEqual(h.calls.last, "setTimeout 300")
        h.push?(Self.state(has: true, biometric: false))
        XCTAssertEqual(ids(runtime), ["turnOff", "change", "autoLock"])
        XCTAssertTrue(elements(runtime, { $0.kind == .text }).map { $0.style.text }.contains("Passcode.AutoLock.Disabled"))
    }

    func testWalletSection() throws {
        let h = Harness()
        let runtime = try runtime(h)
        h.push?(Self.state(has: true, wallet: true, protection: true))
        XCTAssertEqual(ids(runtime), ["turnOff", "change", "autoLock", "touchId", "walletProtection", "walletBiometrics"])
        try tap(runtime, "walletProtection")
        try tap(runtime, "walletBiometrics")
        pump(runtime)
        XCTAssertEqual(h.calls, ["open walletProtection false", "open walletBiometrics true"])
    }

    func testWalletProtectionTapReadsTheCurrentSettingBeforeRedraw() throws {
        let h = Harness()
        let runtime = try runtime(h)
        h.push?(Self.state(has: true, wallet: true, protection: true))
        let row = try XCTUnwrap(elements(runtime, { $0.style.id == "walletProtection" }).first)
        let action = try XCTUnwrap(row.style.onTap)

        runtime.set("data", Self.state(has: true, wallet: true))
        runtime.perform(action: action, on: row)
        XCTAssertEqual(h.calls, ["open walletProtection true"])

        runtime.set("data", .record(["ready": .bool(true), "hasPasscode": .bool(true), "walletAvailable": .bool(true)]))
        runtime.perform(action: action, on: row)
        XCTAssertEqual(h.calls, ["open walletProtection true"])
    }
}
