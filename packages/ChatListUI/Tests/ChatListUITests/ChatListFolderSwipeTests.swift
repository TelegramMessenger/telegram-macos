#if canImport(PlatformMac)
import PlatformMac
#endif
import XCTest
import LoomCore
import PlatformServices
@testable import ChatListUI

final class ChatListFolderSwipeTests: XCTestCase {
    private final class Recorder {
        var scrolls: [[String]] = []
    }

    private func recordingSwipe(_ recorder: Recorder) -> ChatListFolderSwipe {
        let shell = ChatListShell()
        return ChatListFolderSwipe { event, arguments in
            if event == "folderSwipeScroll" { recorder.scrolls.append(arguments.prefix(2).map { $0.asString ?? "?" }) }
            return shell.decide(event, arguments: arguments)
        }
    }

    func testEdgeZonesScaleWithListWidth() {
        let swipe = ChatListFolderSwipe()
        for (width, edge): (CGFloat, CGFloat) in [(180, 36), (300, 60), (500, 100)] {
            let bounds = CGRect(x: 0, y: 0, width: width, height: 600)
            XCTAssertFalse(swipe.startsInCenter(x: edge - 0.01, bounds: bounds))
            XCTAssertTrue(swipe.startsInCenter(x: edge + 0.01, bounds: bounds))
            XCTAssertTrue(swipe.startsInCenter(x: width - edge - 0.01, bounds: bounds))
            XCTAssertFalse(swipe.startsInCenter(x: width - edge + 0.01, bounds: bounds))
        }
    }

    func testOutwardCenterSwipeAtTheEndOfThePagerDoesNotOpenRowActions() {
        let swipe = ChatListFolderSwipe()
        XCTAssertFalse(swipe.consumesUnpagedScroll(phase: .began, momentum: .none, dx: 0, dy: 0, startsInCenter: true))
        XCTAssertTrue(swipe.consumesUnpagedScroll(phase: .active, momentum: .none, dx: -30, dy: 3))
        XCTAssertTrue(swipe.consumesUnpagedScroll(phase: .active, momentum: .none, dx: -6, dy: 40))
        XCTAssertTrue(swipe.consumesUnpagedScroll(phase: .ended, momentum: .none, dx: 0, dy: 0))
        XCTAssertTrue(swipe.consumesUnpagedScroll(phase: .none, momentum: .ended, dx: 0, dy: 0))
        XCTAssertFalse(swipe.consumesUnpagedScroll(phase: .began, momentum: .none, dx: -30, dy: 0))
    }

    func testVerticalScrollAndEdgeRevealPassThrough() {
        let swipe = ChatListFolderSwipe()
        XCTAssertFalse(swipe.consumesUnpagedScroll(phase: .began, momentum: .none, dx: 2, dy: 6, startsInCenter: true))
        XCTAssertFalse(swipe.consumesUnpagedScroll(phase: .active, momentum: .none, dx: 80, dy: 2))
        XCTAssertFalse(swipe.consumesUnpagedScroll(phase: .ended, momentum: .none, dx: 0, dy: 0))
        XCTAssertFalse(swipe.consumesUnpagedScroll(phase: .began, momentum: .none, dx: 20, dy: 0))
        XCTAssertFalse(swipe.consumesUnpagedScroll(phase: .active, momentum: .none, dx: 40, dy: 0))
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

    #if canImport(AppKit)
    func testUnknownNativePhaseReachesTheShellAsActive() {
        let recorder = Recorder()
        let swipe = recordingSwipe(recorder)
        let unknown = PlatformScrollPhase(NSEvent.Phase(rawValue: 1 << 10))
        XCTAssertFalse(swipe.consumesUnpagedScroll(phase: .began, momentum: .none, dx: 0, dy: 0, startsInCenter: true))
        XCTAssertTrue(swipe.consumesUnpagedScroll(phase: unknown, momentum: .none, dx: -30, dy: 1))
        XCTAssertTrue(swipe.consumesUnpagedScroll(phase: .ended, momentum: .none, dx: 0, dy: 0))
        XCTAssertTrue(swipe.consumesUnpagedScroll(phase: .none, momentum: unknown, dx: -10, dy: 0))
        XCTAssertEqual(recorder.scrolls, [["began", ""], ["active", ""], ["ended", ""], ["", "active"]])
    }
    #endif
}
