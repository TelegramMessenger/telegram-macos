import XCTest
@testable import ChatListUI

final class ChatListFolderSwipeTests: XCTestCase {
    final class Recorder {
        var scrolls: [[String]] = []
    }

    func recordingSwipe(_ recorder: Recorder) -> ChatListFolderSwipe {
        let shell = ChatListShell()
        return ChatListFolderSwipe { event, arguments in
            if event == "folderSwipeScroll" { recorder.scrolls.append(arguments.prefix(2).map { $0.asString ?? "?" }) }
            return shell.decide(event, arguments: arguments)
        }
    }

    func testCenterCheckForwardsBothBoundsInListCoordinates() {
        let swipe = ChatListFolderSwipe { event, arguments in
            XCTAssertEqual(event, "folderSwipeCenter")
            XCTAssertEqual(arguments, [80.0, 10.0, 310.0])
            return true
        }
        XCTAssertTrue(swipe.startsInCenter(x: 80, bounds: CGRect(x: 10, y: 0, width: 300, height: 600)))
    }

    func testEmptyPhasesNeverReachTheShell() {
        let recorder = Recorder()
        let swipe = recordingSwipe(recorder)
        XCTAssertFalse(swipe.consumesUnpagedScroll(phase: .none, momentum: .none, dx: -30, dy: 0, startsInCenter: true))
        XCTAssertEqual(recorder.scrolls, [])
    }

    func testMayBeginResetsAStartedSwipe() {
        let recorder = Recorder()
        let swipe = recordingSwipe(recorder)
        XCTAssertFalse(swipe.consumesUnpagedScroll(phase: .began, momentum: .none, dx: 0, dy: 0, startsInCenter: true))
        XCTAssertFalse(swipe.consumesUnpagedScroll(phase: .mayBegin, momentum: .none, dx: 0, dy: 0))
        XCTAssertFalse(swipe.consumesUnpagedScroll(phase: .active, momentum: .none, dx: -30, dy: 0))
        XCTAssertEqual(recorder.scrolls, [["began", ""], ["mayBegin", ""], ["active", ""]])
    }

    func testCancelledSwipeSuppressesItsMomentumOnly() {
        let recorder = Recorder()
        let swipe = recordingSwipe(recorder)
        XCTAssertFalse(swipe.consumesUnpagedScroll(phase: .began, momentum: .none, dx: 0, dy: 0, startsInCenter: true))
        XCTAssertTrue(swipe.consumesUnpagedScroll(phase: .active, momentum: .none, dx: -30, dy: 2))
        XCTAssertTrue(swipe.consumesUnpagedScroll(phase: .cancelled, momentum: .none, dx: 0, dy: 0))
        XCTAssertTrue(swipe.consumesUnpagedScroll(phase: .none, momentum: .began, dx: -12, dy: 0))
        XCTAssertTrue(swipe.consumesUnpagedScroll(phase: .none, momentum: .cancelled, dx: 0, dy: 0))
        XCTAssertFalse(swipe.consumesUnpagedScroll(phase: .none, momentum: .active, dx: -4, dy: 0))
        XCTAssertEqual(recorder.scrolls, [["began", ""], ["active", ""], ["cancelled", ""], ["", "began"], ["", "cancelled"], ["", "active"]])
    }

    func testMomentumOnlyScrollPassesThrough() {
        let recorder = Recorder()
        let swipe = recordingSwipe(recorder)
        XCTAssertFalse(swipe.consumesUnpagedScroll(phase: .none, momentum: .began, dx: -30, dy: 0))
        XCTAssertFalse(swipe.consumesUnpagedScroll(phase: .none, momentum: .active, dx: -20, dy: 0))
        XCTAssertFalse(swipe.consumesUnpagedScroll(phase: .none, momentum: .ended, dx: 0, dy: 0))
        XCTAssertEqual(recorder.scrolls, [["", "began"], ["", "active"], ["", "ended"]])
    }
}
