import AppKit
import LoomCore
import PlatformMac
import PlatformServices
import XCTest
@testable import ChatListUI

final class ChatListFolderSwipeMacTests: XCTestCase {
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
}
