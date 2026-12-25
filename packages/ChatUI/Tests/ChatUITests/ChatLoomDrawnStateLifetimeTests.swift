import Foundation
import PlatformServices
import XCTest
import SwiftSignalKit
@testable import ChatUI

final class ChatLoomDrawnStateLifetimeTests: XCTestCase {
    private final class Flag {
        var value = false
    }

    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    private func pending<T>(_ disposed: Flag) -> Signal<T, NoError> {
        Signal { _ in ActionDisposable { disposed.value = true } }
    }

    private func drain() {
        let drained = expectation(description: "drain main queue")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 5)
    }

    func testStatesAndPendingFetchesFollowRowLifetime() {
        weak var weakRows: ChatLoomDrawnRows?
        weak var weakCard: ChatLoomDrawnCardState?
        weak var weakActions: ChatLoomDrawnRowActionsState?
        let cardDisposed = Flag(), fetchDisposed = Flag()
        autoreleasepool {
            let rows = ChatLoomDrawnRows(textOffset: 0)
            let card = rows.cardState
            card.observe(1, "pending", signal: { self.pending(cardDisposed) as Signal<Int, NoError> })
            let actions = ChatLoomDrawnRowActionsState.state(for: rows)
            actions.fetch("media", [pending(fetchDisposed)])
            weakRows = rows
            weakCard = card
            weakActions = actions
        }
        drain()
        XCTAssertNil(weakRows)
        XCTAssertNil(weakCard)
        XCTAssertNil(weakActions)
        XCTAssertTrue(cardDisposed.value && fetchDisposed.value)

        let liveRows = ChatLoomDrawnRows(textOffset: 0)
        weak var liveCard: ChatLoomDrawnCardState?
        weak var liveActions: ChatLoomDrawnRowActionsState?
        let kept = Flag()
        autoreleasepool {
            let card = liveRows.cardState
            card.observe(1, "pending", signal: { self.pending(kept) as Signal<Int, NoError> })
            liveCard = card
            liveActions = ChatLoomDrawnRowActionsState.state(for: liveRows)
        }
        drain()
        XCTAssertTrue(liveCard === liveRows.cardState)
        XCTAssertTrue(liveActions === ChatLoomDrawnRowActionsState.state(for: liveRows))
        XCTAssertFalse(kept.value)
        withExtendedLifetime(liveRows) {}
    }

    func testActionStateFetchLifecycleAndLocalResourceCompletion() {
        let rows = ChatLoomDrawnRows(textOffset: 0)
        let state = ChatLoomDrawnRowActionsState.state(for: rows)

        let pendingVideo = Flag()
        state.fetch("done", [.complete()])
        state.fetch("photoAndVideo", [.complete(), pending(pendingVideo)])
        XCTAssertEqual(state.fetchCount, 2)
        drain()
        XCTAssertEqual(state.fetchCount, 1)
        state.resourceIsLocal("photoAndVideo")
        XCTAssertEqual(state.fetchCount, 1)
        XCTAssertFalse(pendingVideo.value)
        state.cancelFetch("photoAndVideo")
        XCTAssertEqual(state.fetchCount, 0)
        XCTAssertTrue(pendingVideo.value)

        let first = Flag(), second = Flag()
        state.fetch("media", [pending(first)])
        state.fetch("media", [pending(second)])
        XCTAssertTrue(first.value)
        drain()
        XCTAssertEqual(state.fetchCount, 1)
        XCTAssertFalse(second.value)
        state.resourceIsLocal("other")
        XCTAssertEqual(state.fetchCount, 1)
        state.resourceIsLocal("media")
        XCTAssertEqual(state.fetchCount, 0)
        XCTAssertTrue(second.value)
    }
}
