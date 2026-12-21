import XCTest
import InputDataUI
import LoomCore
import LoomUI
@testable import FeatureScreensUI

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
        var native = LoomUIContext(theme: .light, localize: { $0 })
        native.libraries = libraries
        let view = LoomView(document: document, frame: .init(x: 0, y: 0, width: 480, height: 640), native: native, trust: .app)
        let field = view.secretField("passcode.new")
        XCTAssertTrue(field.isAttached)
        for (passcode, level) in [("x7k2m9", 1), ("x7k2m9p", 2)] {
            field.set(passcode)
            XCTAssertTrue(view.handle("input", [.string("new"), .int(passcode.utf16.count)]))
            let delivered = expectation(description: "strength result")
            DispatchQueue.main.async { delivered.fulfill() }
            wait(for: [delivered], timeout: 2)
            _ = view.runtime.flush()
            XCTAssertEqual(view.runtime.value(of: "level"), .int(level))
        }
    }
}
