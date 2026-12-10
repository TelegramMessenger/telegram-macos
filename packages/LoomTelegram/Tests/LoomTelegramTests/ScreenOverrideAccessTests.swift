import Foundation
import LoomCompiler
@testable import LoomCore
import LoomTelegram
import XCTest

final class ScreenOverrideAccessTests: XCTestCase {
    private var packages: URL {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return root
    }

    func testTheMusicPlayerCanBeChangedWithItsAppFunctions() throws {
        let file = packages.appendingPathComponent("AudioPlayerUI/Sources/AudioPlayerUI/Loom/audio.profileplayer.loom")
        let player = try String(contentsOf: file, encoding: .utf8)
        let modules = LoomScreenBuild.moduleFiles(root: file.deletingLastPathComponent())
        let overrides = LoomTelegramLibraries.registry().refusingSensitive()
        XCTAssertNoThrow(try LoomCompiler.compile(player, prelude: LoomPrelude.telegram, libraries: overrides, trust: .app, modules: modules, sourceID: file.path))
        XCTAssertThrowsError(try LoomCompiler.compile(player, prelude: LoomPrelude.telegram, libraries: overrides, trust: .user, modules: modules, sourceID: file.path)) { error in
            XCTAssertTrue("\(error)".contains("needs app access"), "\(error)")
        }
    }

    func testSensitiveFunctionsAreRefusedInScreenChanges() throws {
        let overrides = LoomTelegramLibraries.registry().refusingSensitive()
        let cases = ["account.logout()": "signs in or out", "sessions.terminateOthers(\"done\")": "ends sessions", "developer.crash()": "crashes the app", "developer.set(\"network\", true)": "changes developer settings", "developer.loomDeveloper()": "opens developer tools", "developer.addAccount()": "signs in or out", "proxy.enable()": "changes how the app connects", "proxy.save(\"socks5\", \"h\", \"1\", \"\", false)": "changes how the app connects"]
        for (call, reason) in cases {
            let library = String(call.prefix { $0 != "." })
            XCTAssertNotNil(overrides.function(String(call.prefix { $0 != "(" })), call)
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
        let offer = try XCTUnwrap(registry.function("giftOffer.confirm"))
        XCTAssertEqual(offer.access, .user)
        XCTAssertEqual(offer.sensitive, .money)
        let document = "import giftOffer\nstate n = 0\non go() { giftOffer.confirm(\"e\", \"t\", \"x\", \"b\", \"c\", []) }\nText(\"x\")"
        XCTAssertNoThrow(try LoomCompiler.compile(document, prelude: LoomPrelude.telegram, libraries: registry, trust: .user))
        XCTAssertThrowsError(try LoomCompiler.compile(document, prelude: LoomPrelude.telegram, libraries: registry.refusingSensitive(), trust: .user)) { error in
            XCTAssertTrue("\(error)".contains("giftOffer.confirm moves money"), "\(error)")
        }
    }
}
