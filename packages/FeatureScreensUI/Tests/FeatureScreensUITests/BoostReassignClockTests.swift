import XCTest
import LoomCore
import LoomTelegram
import LoomUI
import InputDataUI
@testable import FeatureScreensUI

final class BoostReassignClockTests: XCTestCase {
    private func statuses(cooldownUntil: Int, timeDifference: Int) throws -> (coolingDown: Int, ready: Int) {
        let document = try LoomScreenSource.bundled(id: "boost.reassign", bundle: .module).bundledDocument()
        let slot: Value = ["slot": 1, "peerId": "7", "title": "Channel", "avatar": "", "cooldownUntil": .int(cooldownUntil), "expires": .int(cooldownUntil + 30 * 86400)]
        let runtime = LoomRustSession(document: document, environment: DefaultEnvironment(strings: [:]), initialState: [
            "data": ["ready": true, "title": "Target", "avatar": "", "boostsPerGift": 3, "timeDifference": .int(timeDifference), "slots": [slot]],
        ], libraries: LoomTelegramLibraries.registry(), trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        var cooling = 0, ready = 0
        runtime.root.forEachDescendant {
            if $0.style.text.contains("BoostReassign.Status.AvailableIn") { cooling += 1 }
            if $0.style.text.contains("BoostReassign.Status.ExpiresOn") { ready += 1 }
        }
        return (cooling, ready)
    }

    func testTheCooldownOfASlotFollowsTheServersClockOnAnyComputer() throws {
        for difference in [-7200, 0, 7200] {
            let server = Int(Date().timeIntervalSince1970) + difference
            let waiting = try statuses(cooldownUntil: server + 3600, timeDifference: difference)
            XCTAssertEqual(waiting.coolingDown, 1, "a computer \(-difference) seconds off")
            XCTAssertEqual(waiting.ready, 0, "a computer \(-difference) seconds off")
            let free = try statuses(cooldownUntil: server - 3600, timeDifference: difference)
            XCTAssertEqual(free.coolingDown, 0, "a computer \(-difference) seconds off")
            XCTAssertEqual(free.ready, 1, "a computer \(-difference) seconds off")
        }
    }
}
