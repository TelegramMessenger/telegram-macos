import Foundation
import LoomCore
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

    func testBannerOpensTheExportAfterItFinished() {
        let running = RunningExport()
        weak var session: Session?
        var presented: AnyObject?
        var action: ((String, [Value]) -> Void)?
        autoreleasepool {
            let created = Session()
            session = created
            XCTAssertTrue(running.claim(created))
            action = exportBannerAction(created) { presented = $0 }
            running.release(created)
        }
        action?("showProgress", [])
        XCTAssertNotNil(presented)
        XCTAssertTrue(presented === session)
        presented = nil
        action = nil
        XCTAssertNil(session)
    }
}
