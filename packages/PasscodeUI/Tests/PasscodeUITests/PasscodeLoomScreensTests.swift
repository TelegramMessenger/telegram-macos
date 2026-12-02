import XCTest
import InputDataUI
import LoomCore
import LoomUI
@testable import PasscodeUI

final class PasscodeLoomScreensTests: XCTestCase {
    private let screenIds = [
        "passcode.coldstart",
        "settings.passcode",
        "settings.passcode_settings",
    ]

    override func tearDown() {
        screenIds.forEach(LoomScreenRegistry.unregister)
        super.tearDown()
    }

    func testRegisterPopulatesPasscodeScreensWithBundledDocuments() throws {
        PasscodeLoomScreens.register()
        for id in screenIds {
            let entry = try XCTUnwrap(LoomScreenRegistry.entry(id), id)
            XCTAssertEqual(entry.id, id)
            XCTAssertEqual(entry.access, .app)
            XCTAssertEqual(entry.requiresAccount, id == "settings.passcode_settings", id)
            guard case let .bundled(bundledId, bundle) = entry.source else {
                XCTFail("\(id) must be bundled")
                continue
            }
            XCTAssertEqual(bundledId, id)
            XCTAssertNotNil(bundle.url(forResource: id, withExtension: "loomb", subdirectory: "Loom"), id)
        }
    }

    func testSettingsPasscodeBuildsLibrariesWithoutAccount() throws {
        PasscodeLoomScreens.register()
        let entry = try XCTUnwrap(LoomScreenRegistry.entry("settings.passcode"))
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        let config = try XCTUnwrap(entry.makeConfiguration?(environment, nil, LoomScreenArguments()))
        let libraries = try XCTUnwrap(config.libraries)
        let document = try entry.source.bundledDocument()
        let runtime = LoomRuntime(document: document, environment: DefaultEnvironment(strings: [:]), libraries: libraries, trust: .app)
        _ = runtime.flush()
        XCTAssertTrue(runtime.handle("input", [.string("new"), .string("x7k2m9")]))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "level"), .int(1))
        XCTAssertTrue(runtime.handle("input", [.string("new"), .string("x7k2m9p")]))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "level"), .int(2))
    }
}
