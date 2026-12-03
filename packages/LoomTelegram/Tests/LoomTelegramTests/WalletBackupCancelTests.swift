import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class WalletBackupCancelTests: XCTestCase {
    private func runtime(_ calls: @escaping (String) -> Void) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("WalletUI/Sources/WalletUI/Loom/wallet.import.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("walletImport.state") { _, _, _ in { } }
        libraries.implementAction("walletImport.cancel") { _, _ in calls("cancel") }
        libraries.implementAction("wallet.cancelBackup") { _, _ in calls("cancelBackup") }
        libraries.implementAction("ui.done") { _, _ in calls("done") }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        return LoomRuntime(document: document, libraries: libraries, trust: .app)
    }

    func testClosingTheBackupPhraseCheckAsksThroughTheWalletLibrary() throws {
        var calls: [String] = []
        let runtime = try runtime { calls.append($0) }
        runtime.set("backupVerification", .bool(true))
        XCTAssertTrue(runtime.handle("close"))
        XCTAssertEqual(calls, ["cancelBackup"])
    }

    func testClosingAnImportStillCancelsAndLeaves() throws {
        var calls: [String] = []
        let runtime = try runtime { calls.append($0) }
        XCTAssertTrue(runtime.handle("close"))
        XCTAssertEqual(calls, ["cancel", "done"])
    }
}
