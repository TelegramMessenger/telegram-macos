import XCTest
import InputDataUI
import LoomCore
import LoomTelegram
@testable import StarsUI

final class GiftTransferUnlockClockTests: XCTestCase {
    private func unlockLabels(exportDate: Int, timeOffset: Int) throws -> [Element] {
        let document = try LoomScreenSource.bundled(id: "stars.gift.transfer", bundle: .module).bundledDocument()
        let runtime = LoomRustSession(document: document, environment: DefaultEnvironment(strings: [:]), initialState: [
            "destinationTitle": "Wallet", "destinationIcon": "wallet", "exportDate": .int(exportDate), "timeOffset": .int(timeOffset),
            "recipients": ["ready": true, "frequent": [], "contacts": []],
        ], libraries: LoomTelegramLibraries.registry(), trust: .app)
        runtime.activateSources()
        _ = runtime.handle("appear", [])
        _ = runtime.flush()
        var found: [Element] = []
        runtime.root.forEachDescendant { if $0.style.text.contains("Gift.Transfer.SendUnlocks") { found.append($0) } }
        return found
    }

    func testTheUnlockNoticeFollowsTheServersClockOnAnyComputer() throws {
        for offset in [-7200, 0, 7200] {
            let server = Int(Date().timeIntervalSince1970) + offset
            XCTAssertEqual(try unlockLabels(exportDate: server + 3600, timeOffset: offset).count, 1, "locked for an hour, a computer \(-offset) seconds off")
            XCTAssertEqual(try unlockLabels(exportDate: server - 3600, timeOffset: offset).count, 0, "open since an hour, a computer \(-offset) seconds off")
        }
    }
}
