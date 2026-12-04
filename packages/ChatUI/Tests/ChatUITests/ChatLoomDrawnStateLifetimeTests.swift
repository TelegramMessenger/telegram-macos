import AppKit
import XCTest
import SwiftSignalKit
@testable import ChatUI

final class ChatLoomDrawnStateLifetimeTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    private final class Flag {
        var value = false
    }

    private func pending(_ disposed: Flag) -> Signal<Int, NoError> {
        Signal { _ in
            ActionDisposable { disposed.value = true }
        }
    }

    private func drain() {
        let drained = expectation(description: "drain main queue")
        DispatchQueue.main.async {
            drained.fulfill()
        }
        wait(for: [drained], timeout: 5)
    }

    func testStatesAreFreedWithTheirRows() {
        weak var weakRows: ChatLoomDrawnRows?
        weak var weakCard: ChatLoomDrawnCardState?
        weak var weakService: ChatLoomDrawnServiceState?
        weak var weakActions: ChatLoomDrawnRowActionsState?
        let disposed = Flag()
        autoreleasepool {
            let rows = ChatLoomDrawnRows(textOffset: 0)
            let card = ChatLoomDrawnCardState.state(for: rows)
            card.observe(1, "pending", signal: { self.pending(disposed) })
            weakRows = rows
            weakCard = card
            weakService = ChatLoomDrawnService.state(for: rows)
            weakActions = ChatLoomDrawnRowActionsState.state(for: rows)
        }
        drain()
        XCTAssertNil(weakRows)
        XCTAssertNil(weakCard)
        XCTAssertNil(weakService)
        XCTAssertNil(weakActions)
        XCTAssertTrue(disposed.value)
    }

    private func pendingFetch(_ disposed: Flag) -> Signal<Void, NoError> {
        Signal { _ in
            ActionDisposable { disposed.value = true }
        }
    }

    func testFinishedFetchesLeaveTheActionState() {
        let rows = ChatLoomDrawnRows(textOffset: 0)
        let state = ChatLoomDrawnRowActionsState.state(for: rows)
        let disposed = Flag()
        state.fetch("done", [.complete()])
        state.fetch("photoAndVideo", [.complete(), pendingFetch(disposed)])
        XCTAssertEqual(state.fetchCount, 2)
        drain()
        XCTAssertEqual(state.fetchCount, 1)
        state.cancelFetch("photoAndVideo")
        XCTAssertEqual(state.fetchCount, 0)
        XCTAssertTrue(disposed.value)
    }

    func testReplacingAFetchDisposesOnlyThePreviousOne() {
        let rows = ChatLoomDrawnRows(textOffset: 0)
        let state = ChatLoomDrawnRowActionsState.state(for: rows)
        let first = Flag()
        let second = Flag()
        state.fetch("media", [pendingFetch(first)])
        state.fetch("media", [pendingFetch(second)])
        XCTAssertTrue(first.value)
        drain()
        XCTAssertEqual(state.fetchCount, 1)
        XCTAssertFalse(second.value)
        state.cancelFetch("media")
    }

    func testAFetchThatNeverCompletesLeavesOnceItsResourceIsLocal() {
        let rows = ChatLoomDrawnRows(textOffset: 0)
        let state = ChatLoomDrawnRowActionsState.state(for: rows)
        let disposed = Flag()
        state.fetch("media", [pendingFetch(disposed)])
        state.resourceIsLocal("other")
        XCTAssertEqual(state.fetchCount, 1)
        state.resourceIsLocal("media")
        XCTAssertEqual(state.fetchCount, 0)
        XCTAssertTrue(disposed.value)
    }

    func testAPhotoBecomingLocalKeepsItsVideoFetch() {
        let rows = ChatLoomDrawnRows(textOffset: 0)
        let state = ChatLoomDrawnRowActionsState.state(for: rows)
        let video = Flag()
        state.fetch("photo", [.complete(), pendingFetch(video)])
        state.resourceIsLocal("photo")
        XCTAssertEqual(state.fetchCount, 1)
        XCTAssertFalse(video.value)
        state.cancelFetch("photo")
    }

    func testPendingFetchesAreDisposedWithTheChatRows() {
        let disposed = Flag()
        autoreleasepool {
            let rows = ChatLoomDrawnRows(textOffset: 0)
            ChatLoomDrawnRowActionsState.state(for: rows).fetch("media", [pendingFetch(disposed)])
        }
        drain()
        XCTAssertTrue(disposed.value)
    }

    func testStatesLiveAsLongAsTheirRows() {
        let rows = ChatLoomDrawnRows(textOffset: 0)
        weak var weakCard: ChatLoomDrawnCardState?
        weak var weakService: ChatLoomDrawnServiceState?
        weak var weakActions: ChatLoomDrawnRowActionsState?
        let disposed = Flag()
        autoreleasepool {
            let card = ChatLoomDrawnCardState.state(for: rows)
            card.observe(1, "pending", signal: { self.pending(disposed) })
            weakCard = card
            weakService = ChatLoomDrawnService.state(for: rows)
            weakActions = ChatLoomDrawnRowActionsState.state(for: rows)
        }
        drain()
        XCTAssertTrue(weakCard === ChatLoomDrawnCardState.state(for: rows))
        XCTAssertTrue(weakService === ChatLoomDrawnService.state(for: rows))
        XCTAssertTrue(weakActions === ChatLoomDrawnRowActionsState.state(for: rows))
        XCTAssertFalse(disposed.value)
        withExtendedLifetime(rows) {}
    }
}
