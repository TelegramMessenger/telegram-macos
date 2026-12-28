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
    private lazy var running = RunningExport()

    func testOnlyTheRunningSessionCanFreeTheExportSlot() {
        let owner = Session()
        for finished in [nil, Session(), owner] {
            let slot = RunningExport()
            XCTAssertTrue(slot.claim(owner))
            if let finished { slot.release(finished) }
            if finished === owner {
                XCTAssertNil(slot.session)
                XCTAssertTrue(slot.claim(Session()))
            } else {
                XCTAssertTrue(slot.session === owner)
                XCTAssertFalse(slot.claim(Session()))
                XCTAssertTrue(slot.session === owner)
            }
        }
    }

    func testRunningExportStaysAliveWithoutOtherOwners() {
        weak var session: Session?
        autoreleasepool {
            let created = Session()
            session = created
            XCTAssertTrue(running.claim(created))
        }
        XCTAssertNotNil(session)
    }

    func testPreparationHoldsTheSlotUntilTheExportStarts() {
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
        let loggedIn = ValuePromise(true), first = Session()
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
}
