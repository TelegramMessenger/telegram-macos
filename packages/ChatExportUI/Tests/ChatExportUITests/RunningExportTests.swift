import Foundation
import XCTest
@testable import ChatExportUI

private final class Session {}

final class RunningExportTests: XCTestCase {
    func testSecondExportIsRefusedWhileOneRuns() {
        let running = RunningExport()
        let first = Session()
        XCTAssertTrue(running.claim(first))
        XCTAssertFalse(running.claim(Session()))
        XCTAssertTrue(running.session === first)
    }

    func testRunningExportStaysAliveWithoutOtherOwners() {
        let running = RunningExport()
        weak var session: Session?
        autoreleasepool {
            let created = Session()
            session = created
            XCTAssertTrue(running.claim(created))
        }
        XCTAssertNotNil(session)
    }

    func testFinishedExportFreesTheSlot() {
        let running = RunningExport()
        let first = Session()
        XCTAssertTrue(running.claim(first))
        running.release(first)
        XCTAssertNil(running.session)
        XCTAssertTrue(running.claim(Session()))
    }

    func testFinishingAnotherSessionKeepsTheRunningOne() {
        let running = RunningExport()
        let first = Session()
        XCTAssertTrue(running.claim(first))
        running.release(Session())
        XCTAssertTrue(running.session === first)
    }
}
