import Foundation
import LoomCore
import SwiftSignalKit
import XCTest
@testable import ChatExportUI

private final class Session {}
#if !canImport(Darwin)
private func autoreleasepool(invoking body: () -> Void) { body() }
#endif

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

    func testPreparationHoldsTheSlotUntilTheExportStarts() {
        let running = RunningExport()
        let preparation = RunningExport.Preparation()
        XCTAssertTrue(running.claim(preparation))
        XCTAssertFalse(running.claim(RunningExport.Preparation()))
        running.release(RunningExport.Preparation())
        XCTAssertTrue(running.session === preparation)
        running.release(preparation)
        let started = Session()
        XCTAssertTrue(running.claim(started))
        running.release(preparation)
        XCTAssertTrue(running.session === started)
    }

    func testLogOutEndsOnlyARunningExport() {
        let running = RunningExport(), loggedIn = ValuePromise(true), first = Session()
        var ended = 0
        XCTAssertTrue(running.claim(first, while: loggedIn.get()) { ended += 1 })
        running.release(first)
        loggedIn.set(false)
        loggedIn.set(true)
        XCTAssertTrue(running.claim(first, while: loggedIn.get()) { ended += 1 })
        XCTAssertEqual(ended, 0)
        loggedIn.set(false)
        XCTAssertEqual(ended, 1)
        XCTAssertNil(running.session)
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
