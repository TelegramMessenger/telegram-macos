import Foundation
import LoomCompiler
@testable import LoomCore
import LoomTelegram
import XCTest

final class ScreenOverrideAccessTests: XCTestCase {
    func testTheMusicPlayerCanBeChangedWithItsAppFunctions() throws {
        let file = featureLoomFile("FeatureScreensUI/Sources/FeatureScreensUI/Loom/audio.profileplayer.loom")
        let overrides = LoomTelegramLibraries.registry().refusingSensitive()
        XCTAssertNoThrow(try compileFeatureLoom(file, libraries: overrides, trust: .app))
        XCTAssertThrowsError(try compileFeatureLoom(file, libraries: overrides, trust: .user)) { error in
            XCTAssertTrue("\(error)".contains("needs app access"), "\(error)")
        }
    }

    func testSensitiveFunctionsAreRefusedInScreenChanges() throws {
        let overrides = LoomTelegramLibraries.registry().refusingSensitive()
        let cases = ["account.logout()": "signs in or out", "await sessions.terminateOthers()": "ends sessions", "developer.crash()": "crashes the app", "developer.set(\"network\", true)": "changes developer settings", "developer.loomDeveloper()": "opens developer tools", "developer.addAccount()": "signs in or out", "proxy.enable()": "changes how the app connects", "proxy.save(\"socks5\", \"h\", \"1\", \"\", false)": "changes how the app connects"]
        for (call, reason) in cases {
            let name = call.hasPrefix("await ") ? String(call.dropFirst(6)) : call
            let library = String(name.prefix { $0 != "." })
            XCTAssertNotNil(overrides.function(String(name.prefix { $0 != "(" })), call)
            let document = "import \(library)\nstate n = 0\non go() { \(call) }\nText(\"x\")"
            XCTAssertThrowsError(try LoomCompiler.compile(document, prelude: LoomPrelude.telegram, libraries: overrides, trust: .app)) { error in
                XCTAssertTrue("\(error)".contains(reason), "\(error)")
            }
        }
        XCTAssertEqual(overrides.function("account.logout")?.sensitive, .signIn)
        XCTAssertNil(overrides.function("account.isPremium")?.sensitive)
    }

    func testSensitiveFunctionsAreRefusedWhateverTheirAccess() throws {
        let registry = LoomTelegramLibraries.registry()
        XCTAssertGreaterThan(registry.sensitiveFunctions.count, 50)
        let offer = try XCTUnwrap(registry.function("ui.balanceHaptic"))
        XCTAssertEqual(offer.access, .user)
        XCTAssertEqual(offer.sensitive, .money)
        let document = "import ui\nstate n = 0\non go() { ui.balanceHaptic() }\nText(\"x\")"
        XCTAssertNoThrow(try LoomCompiler.compile(document, prelude: LoomPrelude.telegram, libraries: registry, trust: .user))
        XCTAssertThrowsError(try LoomCompiler.compile(document, prelude: LoomPrelude.telegram, libraries: registry.refusingSensitive(), trust: .user)) { error in
            XCTAssertTrue("\(error)".contains("ui.balanceHaptic moves money"), "\(error)")
        }
    }
}
