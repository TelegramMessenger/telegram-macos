import XCTest
@testable import LocalAgent

final class LocalAgentLockdownSyncTests: LocalAgentTestCase {
    func testLockdownSyncPostsOnlyWhenTeleharnessDisagrees() {
        let now = Date()
        XCTAssertFalse(LocalAgentLockdownSync.shouldPost(local: true, remote: true, unsupportedSince: nil, now: now))
        XCTAssertFalse(LocalAgentLockdownSync.shouldPost(local: false, remote: false, unsupportedSince: nil, now: now))
        XCTAssertTrue(LocalAgentLockdownSync.shouldPost(local: true, remote: false, unsupportedSince: nil, now: now))
        XCTAssertTrue(LocalAgentLockdownSync.shouldPost(local: false, remote: true, unsupportedSince: nil, now: now))
        XCTAssertTrue(LocalAgentLockdownSync.shouldPost(local: true, remote: nil, unsupportedSince: nil, now: now), "an older Dictator is tried once")
        XCTAssertFalse(LocalAgentLockdownSync.shouldPost(local: true, remote: nil, unsupportedSince: now.addingTimeInterval(-60), now: now), "and not again every poll")
        XCTAssertTrue(LocalAgentLockdownSync.shouldPost(local: true, remote: nil, unsupportedSince: now.addingTimeInterval(-LocalAgentLockdownSync.unsupportedRetry), now: now))
    }

    func testStatusReadsLockdown() {
        XCTAssertEqual(LocalAgentStatus(["lockdown": true]).lockdown, true)
        XCTAssertNil(LocalAgentStatus([:]).lockdown)
    }
}
