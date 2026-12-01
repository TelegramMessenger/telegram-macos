import XCTest
@testable import AgentHarnessApp

final class DictationDownloadBackoffTests: XCTestCase {
    func testARepeatedSpeechModelDownloadWaitsLongerEachTime() {
        XCTAssertEqual(DictationController.downloadBackoff(0), 0, "the first download starts at once")
        XCTAssertEqual(DictationController.downloadBackoff(1), 30)
        XCTAssertEqual(DictationController.downloadBackoff(2), 300)
        XCTAssertEqual(DictationController.downloadBackoff(3), 1800)
        XCTAssertEqual(DictationController.downloadBackoff(40), 1800, "it never retries more often than every 30 minutes")
    }

    @MainActor
    func testOneMissedAnswerDoesNotTakeTinyasrOutOfDictation() {
        XCTAssertTrue(DictationController.tinyKeepsReady(ready: true, failures: 1))
        XCTAssertTrue(DictationController.tinyKeepsReady(ready: true, failures: DictationController.tinyGrace - 1))
        XCTAssertFalse(DictationController.tinyKeepsReady(ready: true, failures: DictationController.tinyGrace), "after a few missed answers in a row dictation goes back to the Mac's recognizer")
        XCTAssertFalse(DictationController.tinyKeepsReady(ready: false, failures: 1), "a service that was never ready is not trusted")
        XCTAssertLessThan(DictationController.tinyGrace, DictationController.tinyPatience)
    }

    func testDictationChecksItsStatusRarelyWhileItIsOff() {
        XCTAssertEqual(DictationController.refreshInterval(active: true), DictationController.refreshInterval)
        XCTAssertEqual(DictationController.refreshInterval(active: false), DictationController.idleRefreshInterval)
        XCTAssertGreaterThanOrEqual(DictationController.idleRefreshInterval, 10 * DictationController.refreshInterval, "with dictation off the Mac isn't woken every 1.5 s for permission checks")
    }
}
