import Foundation
import InputDataUI
import LoomUI
@testable import TelegramStart
import XCTest

final class StartFailureTests: XCTestCase {
    func testEveryReasonIsSaidAndOnlyANewerProfileCannotBeTriedAgain() {
        for (error, reason) in [(DatabaseKey.Failure.locked, "The system keyring is locked, unlock it and start again"), (.lost, "The system keyring doesn't have the key of the databases")] {
            let failure = StartFailure(error)
            XCTAssertEqual([failure.title, failure.info], ["Telegram Can't Open Its Data Folder", reason])
            XCTAssertTrue(failure.canTryAgain)
        }
        XCTAssertEqual(StartFailure(StartAccounts.AlreadyRunning()).info, "Telegram is already running with this folder")
        XCTAssertEqual(StartFailure(CocoaError(.fileWriteNoPermission)).info.isEmpty, false)
        XCTAssertFalse(StartFailure(TelegramStart.NewerProfile()).canTryAgain)
    }

    func testTheWindowClosesWithTheAnswer() {
        for tryAgain in [true, false] {
            let message = StartFailureWindow(StartFailure(DatabaseKey.Failure.locked), size: CGSize(width: 900, height: 640))
            XCTAssertEqual(LoomModals.controllers(in: message.window).count, 1)
            message.close(tryingAgain: tryAgain)
            XCTAssertEqual(message.triesAgain, tryAgain)
            XCTAssertFalse(message.window.isVisible)
        }
    }
}
