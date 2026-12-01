import XCTest
@testable import HarnessCore

final class DictationKeyboardMoveTests: XCTestCase {
    func testTheKeyboardMovesOnlyWhenAThirdAppTakesIt() {
        XCTAssertFalse(DictationPasteRules.keyboardMoved(atPress: nil, pressApp: 10, now: 20))
        XCTAssertFalse(DictationPasteRules.keyboardMoved(atPress: 10, pressApp: 10, now: nil))
        XCTAssertFalse(DictationPasteRules.keyboardMoved(atPress: 10, pressApp: 10, now: 10))
        XCTAssertTrue(DictationPasteRules.keyboardMoved(atPress: 10, pressApp: 10, now: 20))
    }

    func testAPanelThatHadTheKeyboardAtThePressKeepsIt() {
        XCTAssertFalse(DictationPasteRules.keyboardMoved(atPress: 30, pressApp: 10, now: 30))
        XCTAssertFalse(DictationPasteRules.keyboardMoved(atPress: 30, pressApp: 10, now: 10))
        XCTAssertTrue(DictationPasteRules.keyboardMoved(atPress: 30, pressApp: 10, now: 20))
    }

    func testAMovedKeyboardCopiesAndNamesTheApp() {
        let notes = DictationPasteApp(pid: 10, bundleIdentifier: "com.apple.Notes")
        let me = DictationPasteApp(pid: 12, bundleIdentifier: "org.telegram.agent-harness", isTeleharness: true)
        func route(front: DictationPasteApp? = notes, secureNow: Bool = false, moved: DictationKeyboardMove?) -> DictationPasteRoute {
            DictationPasteRules.route(mode: .continue, press: notes, front: front, secureAtPress: false, secureNow: secureNow, trusted: true, agentDesktopKey: false, keyboardMoved: moved)
        }
        XCTAssertEqual(route(moved: nil), .paste)
        XCTAssertEqual(route(moved: DictationKeyboardMove(pid: 20, app: "Claude")), .copy("Claude took the keyboard — copied, press ⌘V"))
        XCTAssertEqual(route(moved: DictationKeyboardMove(pid: 20, app: nil)), .copy(DictationPasteRules.keyboardMovedMessage))
        XCTAssertEqual(route(moved: DictationKeyboardMove(pid: 20, app: "")), .copy(DictationPasteRules.keyboardMovedMessage))
        XCTAssertEqual(route(secureNow: true, moved: DictationKeyboardMove(pid: 20, app: "Claude")), .secureField)
        XCTAssertEqual(route(front: me, moved: DictationKeyboardMove(pid: 12, app: "Dictator")), .reactivate(notes))
    }

    func testALiveTypingRouteStopsWhenTheKeyboardMoved() {
        let notes = DictationPasteApp(pid: 10, bundleIdentifier: "com.apple.Notes")
        let route = DictationPasteRules.route(mode: .continue, press: notes, front: notes, secureAtPress: false, secureNow: false, trusted: true, agentDesktopKey: false, keyboardMoved: DictationKeyboardMove(pid: 20, app: "Claude"))
        XCTAssertFalse(DictationLiveTyping.allows(route: route, press: notes, front: notes, sameElement: true))
    }
}

final class DictationKeyRoutingTests: XCTestCase {
    func testKeysAreMisroutedOnlyWhenTheFieldIsInAnotherWindowThanTheKeyWindow() {
        XCTAssertFalse(DictationKeyRouting.misrouted(focusedWindow: 1, elementWindow: 1, equal: ==))
        XCTAssertTrue(DictationKeyRouting.misrouted(focusedWindow: 1, elementWindow: 2, equal: ==))
        XCTAssertFalse(DictationKeyRouting.misrouted(focusedWindow: nil, elementWindow: 2, equal: ==))
        XCTAssertFalse(DictationKeyRouting.misrouted(focusedWindow: 1, elementWindow: nil, equal: ==))
    }

    func testAnAccessibilityInsertCountsOnlyWhenTheFieldGrewByTheText() {
        XCTAssertTrue(DictationKeyRouting.inserted(before: 10, after: 16, text: " hello"))
        XCTAssertFalse(DictationKeyRouting.inserted(before: 10, after: 10, text: " hello"))
        XCTAssertFalse(DictationKeyRouting.inserted(before: nil, after: 16, text: " hello"))
        XCTAssertTrue(DictationKeyRouting.inserted(before: 0, after: 5, text: "Привет"[...].prefix(5).description))
    }
}

final class DictationTypistQueueTests: XCTestCase {
    func testPiecesComeOutInTheOrderTheyWereTypedEvenWithEqualDeadlines() {
        var queue = DictationTypistQueue<String>()
        queue.add(" сегодня", due: 100)
        queue.add(" хорошая", due: 100)
        queue.add(" погода", due: 100)
        XCTAssertNil(queue.next(now: 99))
        XCTAssertEqual(queue.next(now: 100), " сегодня")
        XCTAssertEqual(queue.next(now: 100), " хорошая")
        XCTAssertEqual(queue.next(now: 100), " погода")
        XCTAssertNil(queue.next(now: 200))
    }

    func testALaterTimerFiringFirstStillPostsTheEarlierPieceFirst() {
        var queue = DictationTypistQueue<String>()
        queue.add("a", due: 100)
        queue.add("b", due: 140)
        XCTAssertEqual(queue.next(now: 150), "a")
        XCTAssertEqual(queue.next(now: 150), "b")
        XCTAssertTrue(queue.isEmpty)
    }

    func testOwnTextIsReachedOnlyFromTheMainThread() {
        XCTAssertTrue(DictationKeyRouting.canReachText(pid: 501, own: 77, onMain: false))
        XCTAssertTrue(DictationKeyRouting.canReachText(pid: 501, own: 77, onMain: true))
        XCTAssertFalse(DictationKeyRouting.canReachText(pid: 77, own: 77, onMain: false))
        XCTAssertTrue(DictationKeyRouting.canReachText(pid: 77, own: 77, onMain: true))
    }
}
