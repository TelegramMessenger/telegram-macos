import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

final class AuthUpdateFlowTests: XCTestCase {
    private final class Driver {
        var updateStatus: ((Value) -> Void)?
        var tick: ((Value) -> Void)?
        var timerArguments: [[Value]] = []
        var installs = 0
        var ages = true

        func status(_ phase: String) {
            updateStatus?(.record([
                "phase": .string(phase),
                "ages": .bool(ages),
                "accentRGB": ["red": 0, "green": 0, "blue": 0],
                "greenRGB": ["red": 0, "green": 0, "blue": 0],
                "redRGB": ["red": 1, "green": 1, "blue": 1],
            ]))
        }
    }

    private func screen(_ driver: Driver) throws -> LoomRuntime {
        var packages = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { packages.deleteLastPathComponent() }
        let file = packages.appendingPathComponent("AuthUI/Sources/AuthUI/Loom/auth.root.loom")
        let source = try String(contentsOf: file, encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("auth.state") { _, _, update in
            update(.record([
                "ready": .bool(true),
                "step": .string("phone"),
                "stepIndex": .int(2),
                "hasOtherAccounts": .bool(false),
                "proxyReady": .bool(true),
                "proxyForceHidden": .bool(true),
                "proxyHasServers": .bool(false),
                "proxyEnabled": .bool(false),
                "proxyHasActiveServer": .bool(false),
                "proxyConnection": .string("online"),
                "languageTitle": .string(""),
                "languageCode": .string(""),
                "prompt": .record([
                    "id": .int(0),
                    "kind": .string(""),
                    "value": .string(""),
                    "secondary": .string(""),
                ]),
            ]))
            return {}
        }
        libraries.implementSource("authUpdate.status") { _, _, update in
            driver.updateStatus = update
            driver.status("unavailable")
            return {}
        }
        libraries.implementSource("time.tick") { arguments, _, update in
            let previous = driver.timerArguments.last
            driver.timerArguments.append(arguments)
            if previous?[2] != arguments[2] {
                update(.int(0))
            }
            driver.tick = arguments[3].isTruthy ? update : nil
            return {}
        }
        libraries.implementAction("authUpdate.install") { _, _ in
            driver.installs += 1
        }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let runtime = LoomRuntime(document: document, environment: DefaultEnvironment(strings: ["Update.UpdateTelegram": "Update Telegram"]), libraries: libraries, trust: .app)
        runtime.activateSources()
        return runtime
    }

    private func element(_ id: String, in runtime: LoomRuntime) -> Element? {
        _ = runtime.flush()
        func find(_ element: Element) -> Element? {
            if element.style.id == id { return element }
            return element.children.lazy.compactMap(find).first
        }
        return find(runtime.root)
    }

    private func tapUpdate(_ runtime: LoomRuntime) throws {
        let banner = try XCTUnwrap(element("install-update", in: runtime))
        runtime.perform(action: try XCTUnwrap(banner.style.onTap), on: banner)
        _ = runtime.flush()
    }

    func testVisibilityAndInstallFlow() throws {
        let driver = Driver()
        let runtime = try screen(driver)
        XCTAssertNil(element("install-update", in: runtime))
        driver.status("installing")
        XCTAssertNil(element("install-update", in: runtime))

        driver.status("ready")
        XCTAssertNil(element("progress", in: runtime))
        try tapUpdate(runtime)
        XCTAssertEqual(driver.installs, 1)

        driver.status("installing")
        XCTAssertNotNil(element("progress", in: runtime))
        try tapUpdate(runtime)
        XCTAssertEqual(driver.installs, 1)
        XCTAssertEqual(runtime.value(of: "updateVisible"), .bool(true))

        driver.status("unavailable")
        XCTAssertNil(element("install-update", in: runtime))
        XCTAssertEqual(runtime.value(of: "updateVisible"), .bool(false))
        XCTAssertNil(driver.tick)
    }

    func testUrgencyEscalatesAndRestartsForTheNextUpdate() throws {
        let driver = Driver()
        let runtime = try screen(driver)
        driver.status("ready")
        let banner = try XCTUnwrap(element("install-update", in: runtime))
        XCTAssertEqual(driver.timerArguments.last, [.int(86_400_000), .int(2), .int(1), .bool(true)])
        let accent = banner.style.backdrop

        driver.tick?(.int(1))
        let important = try XCTUnwrap(element("install-update", in: runtime)).style.backdrop
        XCTAssertNotEqual(important, accent)

        driver.tick?(.int(2))
        let critical = try XCTUnwrap(element("install-update", in: runtime)).style.backdrop
        XCTAssertNotEqual(critical, important)

        driver.status("unavailable")
        XCTAssertNil(element("install-update", in: runtime))
        driver.status("ready")
        XCTAssertEqual(try XCTUnwrap(element("install-update", in: runtime)).style.backdrop, accent)
        XCTAssertEqual(runtime.value(of: "updateAge"), .int(0))
        XCTAssertEqual(driver.timerArguments.last, [.int(86_400_000), .int(2), .int(2), .bool(true)])

        driver.status("critical")
        XCTAssertEqual(try XCTUnwrap(element("install-update", in: runtime)).style.backdrop, critical)
        XCTAssertNil(driver.tick)
        driver.status("ready")
        XCTAssertEqual(try XCTUnwrap(element("install-update", in: runtime)).style.backdrop, critical)
        XCTAssertEqual(runtime.value(of: "updateCritical"), .bool(true))
    }

    func testStoreUpdateDismissesOnTapAndStaysAtCommonTintWithoutTicking() throws {
        let driver = Driver()
        driver.ages = false
        let runtime = try screen(driver)
        driver.status("ready")
        let initial = try XCTUnwrap(element("install-update", in: runtime)).style.backdrop
        try tapUpdate(runtime)
        XCTAssertEqual(driver.installs, 1)
        driver.status("unavailable")
        XCTAssertNil(element("install-update", in: runtime))
        XCTAssertEqual(runtime.value(of: "updateVisible"), .bool(false))

        driver.status("ready")
        XCTAssertEqual(try XCTUnwrap(element("install-update", in: runtime)).style.backdrop, initial)
        XCTAssertEqual(runtime.value(of: "updateAge"), .int(0))
        XCTAssertNil(driver.tick)
        XCTAssertEqual(driver.timerArguments.last?[3], .bool(false))
    }
}
