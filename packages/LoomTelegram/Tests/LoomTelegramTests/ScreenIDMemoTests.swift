@testable import LoomTelegram
import XCTest

final class ScreenIDMemoTests: XCTestCase {
    func testEachIDIsCheckedOnceAndAnswersMatchTheCheck() {
        let memo = LoomScreenIDMemo { $0.hasPrefix("auth.") }
        for _ in 0..<5 {
            XCTAssertTrue(memo("auth.code"))
            XCTAssertFalse(memo("chat.screen"))
        }
        XCTAssertEqual(memo.checks, 2)
    }

    func testTheMemoStaysBoundedAndChecksEvictedIDsAgain() {
        let memo = LoomScreenIDMemo { _ in false }
        for index in 0..<(LoomScreenIDMemo.capacity + 10) { _ = memo("screen.\(index)") }
        XCTAssertEqual(memo.checks, LoomScreenIDMemo.capacity + 10)
        _ = memo("screen.\(LoomScreenIDMemo.capacity + 5)")
        XCTAssertEqual(memo.checks, LoomScreenIDMemo.capacity + 10)
        _ = memo("screen.0")
        XCTAssertEqual(memo.checks, LoomScreenIDMemo.capacity + 11)
    }

    func testProtectedScreensKeepTheirAnswerAcrossRepeatedChecks() {
        for _ in 0..<3 {
            XCTAssertTrue(LoomSkinPolicy.isProtected("passcode.enter"))
            XCTAssertTrue(LoomSkinPolicy.isProtected("settings.privacy.selective"))
            XCTAssertFalse(LoomSkinPolicy.isProtected("chat.screen"))
            XCTAssertFalse(LoomSkinPolicy.isProtected("settings.root"))
        }
    }
}
