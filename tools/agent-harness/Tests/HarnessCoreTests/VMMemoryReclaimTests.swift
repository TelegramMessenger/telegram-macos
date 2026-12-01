import XCTest
@testable import HarnessCore

final class VMMemoryReclaimTests: XCTestCase {
    func testWaitsForTenIdleMinutesAndHalfAnHourBetweenRuns() {
        XCTAssertFalse(VMMemoryReclaim.shouldReclaim(idleFor: 599, sinceLast: nil))
        XCTAssertTrue(VMMemoryReclaim.shouldReclaim(idleFor: 600, sinceLast: nil))
        XCTAssertFalse(VMMemoryReclaim.shouldReclaim(idleFor: 3600, sinceLast: 1799))
        XCTAssertTrue(VMMemoryReclaim.shouldReclaim(idleFor: 3600, sinceLast: 1800))
    }

    func testTargetLeavesTheGuestWhatItUsesPlusAMargin() {
        XCTAssertEqual(VMMemoryReclaim.target(configuredMB: 4096, availableMB: 1703), 4096 - (1703 - 512))
        XCTAssertEqual(VMMemoryReclaim.target(configuredMB: 8192, availableMB: 6000), 8192 - (6000 - 512))
    }

    func testNeverSqueezesBelowTheFloor() {
        XCTAssertEqual(VMMemoryReclaim.floor(configuredMB: 4096), 1024)
        XCTAssertEqual(VMMemoryReclaim.floor(configuredMB: 16384), 4096)
        XCTAssertEqual(VMMemoryReclaim.target(configuredMB: 4096, availableMB: 3900), 1024)
        XCTAssertEqual(VMMemoryReclaim.target(configuredMB: 16384, availableMB: 15000), 4096)
        XCTAssertNil(VMMemoryReclaim.target(configuredMB: 1024, availableMB: 900))
    }

    func testSkipsWhenThereIsLittleToGain() {
        XCTAssertNil(VMMemoryReclaim.target(configuredMB: 4096, availableMB: 500))
        XCTAssertNil(VMMemoryReclaim.target(configuredMB: 4096, availableMB: 700))
        XCTAssertEqual(VMMemoryReclaim.target(configuredMB: 4096, availableMB: 768), 4096 - 256)
        XCTAssertNil(VMMemoryReclaim.target(configuredMB: 4096, availableMB: 0))
    }
}
