import XCTest
@testable import StoryViewerPolicy

final class StoryReplyActionGateTests: XCTestCase {
    private struct Story: Equatable { let author: Int; let id: Int }
    private typealias Scope = StoryReplyScope<Int, Story, Int>

    private func scope(peer: Int? = 1, author: Int = 1, id: Int = 7, closed: Bool = false, live: Bool = false, call: Int? = nil) -> Scope {
        Scope(peer: peer, story: Story(author: author, id: id), closed: closed, live: live, call: call)
    }

    func testEveryIdentityChangePermanentlyInvalidatesPriorReply() {
        let original = scope()
        for changed in [scope(peer: 2), scope(author: 2), scope(id: 8), scope(closed: true), scope(live: true), scope(call: 3)] {
            let gate = StoryReplyActionGate(closed: false)
            let check = gate.captureValidity()
            gate.update(from: original, to: original)
            XCTAssertTrue(check())
            gate.update(from: original, to: changed)
            XCTAssertFalse(check())
            gate.update(from: changed, to: original)
            XCTAssertFalse(check())
            XCTAssertTrue(gate.captureValidity()())
        }
    }

    func testClosedAndLiveStreamScopeTransitions() {
        let closed = scope(closed: true), open = scope(), waiting = scope(live: true)
        let gate = StoryReplyActionGate(closed: true)
        let closedReply = gate.captureValidity()
        XCTAssertFalse(closedReply())
        gate.update(from: closed, to: open)
        XCTAssertFalse(closedReply())
        let reply = gate.captureValidity()
        gate.update(from: open, to: waiting)
        XCTAssertFalse(reply())
        let waitingReply = gate.captureValidity()
        let first = scope(live: true, call: 31), second = scope(live: true, call: 32)
        gate.update(from: waiting, to: first)
        XCTAssertFalse(waitingReply())
        let liveReply = gate.captureValidity()
        gate.update(from: first, to: second)
        XCTAssertFalse(liveReply())
    }

    func testIndependentActionsAreConsumedOnlyOnce() {
        let gate = StoryReplyActionGate(closed: false)
        let first = gate.captureAction(), second = gate.captureAction(), valid = gate.captureValidity()
        XCTAssertTrue(first())
        XCTAssertFalse(first())
        XCTAssertTrue(second())
        XCTAssertFalse(second())
        XCTAssertTrue(valid())
        XCTAssertTrue(valid())
        let pending = gate.captureAction()
        gate.update(from: scope(), to: scope(author: 2))
        XCTAssertFalse(pending())
        gate.update(from: scope(author: 2), to: scope())
        XCTAssertFalse(pending())
    }

    func testCapturedClosuresDoNotKeepViewerGateAlive() {
        var gate: StoryReplyActionGate? = StoryReplyActionGate(closed: false)
        weak var weakGate = gate
        let validity = gate!.captureValidity(), action = gate!.captureAction()
        XCTAssertTrue(validity())
        gate = nil
        XCTAssertNil(weakGate)
        XCTAssertFalse(validity())
        XCTAssertFalse(action())
        XCTAssertFalse(action())
    }
    func testScopeGateMatchesPreviousViewerRulesAcrossTransitions() {
        // Keep the original viewer's individual comparison expression as the oracle.
        final class PreviousGate {
            var current: Scope
            var revision = 0
            init(_ current: Scope) { self.current = current }
            func update(from old: Scope, to new: Scope) {
                current = new
                if old.peer != new.peer || old.story != new.story || old.closed != new.closed || old.live != new.live || old.call != new.call { revision += 1 }
            }
            func validity() -> () -> Bool {
                let captured = revision
                return { [weak self] in
                    guard let self, !self.current.closed else { return false }
                    return self.revision == captured
                }
            }
            func action() -> () -> Bool {
                let isCurrent = validity()
                var consumed = false
                return {
                    guard !consumed else { return false }
                    consumed = true
                    return isCurrent()
                }
            }
        }
        let possible = [scope(), scope(peer: nil), scope(author: 2), scope(id: 8), scope(closed: true), scope(live: true), scope(live: true, call: 4), scope(live: true, call: 5)]
        let steps = [0, 0, 2, 0, 4, 4, 0, 5, 6, 7, 5, 1, 3, 0]
        for initial in possible {
            var current = initial
            let old = PreviousGate(initial), new = StoryReplyActionGate(closed: initial.closed)
            var validity: [(() -> Bool, () -> Bool)] = []
            var actions: [(() -> Bool, () -> Bool)] = []
            for (i, step) in steps.enumerated() {
                validity.append((old.validity(), new.captureValidity()))
                actions.append((old.action(), new.captureAction()))
                let next = possible[step]
                // Every third step uses a captured outer snapshot, as a nested native update can.
                let prior = i % 3 == 2 ? initial : current
                old.update(from: prior, to: next)
                new.update(from: prior, to: next)
                current = next
                for (a, b) in validity { XCTAssertEqual(a(), b()) }
                for (index, pair) in actions.enumerated() where (index + i) % 3 == 0 { XCTAssertEqual(pair.0(), pair.1()) }
            }
            for (a, b) in actions { XCTAssertEqual(a(), b()); XCTAssertEqual(a(), b()) }
        }
    }

}
