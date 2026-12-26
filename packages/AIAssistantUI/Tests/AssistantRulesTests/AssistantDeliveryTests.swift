import XCTest
@testable import AssistantRules

class AssistantOutboxTestCase: XCTestCase {
    var store = QueueStore()
    lazy var outbox = AssistantOutbox(history: store)

    override func setUp() {
        super.setUp()
        store = QueueStore()
        outbox = AssistantOutbox(history: store)
    }
}

final class AssistantDeliveryTests: AssistantOutboxTestCase {
    private func step(compacting: Bool = false, answering: Bool = false, checksTurns: Bool = true, parent: String? = nil) -> String {
        switch outbox.step(compacting: compacting, answering: answering, checksTurns: checksTurns, parent: { parent }) {
        case .wait: return "wait"
        case let .change(record, turn, change): return "change \(record.text) \(turn) \(change.text ?? "remove")"
        case let .offer(record, after): return "offer \(record.text) after \(after)"
        case let .check(head): return "check \(head.token)"
        case .deliver: return "deliver"
        }
    }

    private func recover(_ head: QueueDelivery?, _ listed: [QueueTurn]) throws -> String {
        switch outbox.recover(try XCTUnwrap(head), listed: listed) {
        case .restart: return "restart"
        case let .queued(turn): return "queued \(turn)"
        case let .delivered(turn): return "delivered \(turn)"
        case let .adopt(turn): return "adopt \(turn.id)"
        case let .offer(record, after): return "offer \(record.text) after \(after)"
        case .deliver: return "deliver"
        }
    }

    func testAnEmptyQueueWaits() {
        XCTAssertEqual(step(), "wait")
    }

    func testANewMessageIsSentAndATriedOneIsCheckedFirst() {
        store.wait("a", order: 1)
        XCTAssertEqual(step(), "deliver")
        store.update(id: 1) { $0.delivery?.attempted = true }
        XCTAssertEqual(step(), "check t1", "it may already be there, so it isn't sent again blindly")
        XCTAssertEqual(step(checksTurns: false), "deliver")
    }

    func testNothingIsSentWhileAnotherMessageIsOnItsWay() {
        store.wait("a", order: 1)
        store.wait("b", order: 2, attempted: true, native: .init(after: "now", turn: "two", change: .init(text: "edited")))
        XCTAssertTrue(outbox.claim("t1"))
        XCTAssertEqual(step(), "wait")
    }

    func testNothingIsSentWhileTheStorageIsLocked() {
        store.wait("a", order: 1)
        store.isStorageAvailable = false
        XCTAssertEqual(step(), "wait")
    }

    func testCompactingHoldsMessagesButNotTheirChanges() {
        store.wait("a", order: 1)
        XCTAssertEqual(step(compacting: true), "wait")
        store.wait("b", order: 2, attempted: true, native: .init(after: "now", turn: "two", change: .init(text: "edited")))
        XCTAssertEqual(step(compacting: true), "change b two edited")
    }

    func testAChangeGoesFirstAndAnUnansweredOfferIsRepeatedBeforeIt() {
        store.wait("a", order: 1)
        store.wait("b", order: 2, attempted: true, native: .init(after: "now", turn: nil, change: .init(text: nil)))
        XCTAssertEqual(step(answering: true, parent: "now"), "offer b after now")
        store.update(id: 2) { $0.delivery?.native?.turn = "two" }
        XCTAssertEqual(step(answering: true, parent: "now"), "change b two remove")
    }

    func testAnAcceptedOfferIsNotMadeAgain() {
        store.wait("a", order: 1, attempted: true, native: .init(after: "now", turn: "one"))
        XCTAssertEqual(step(answering: true, parent: "now"), "wait")
        XCTAssertEqual(step(), "check t1")
    }

    func testDuringAnAnswerMessagesAreOnlyOffered() {
        store.wait("a", order: 1)
        XCTAssertEqual(step(answering: true), "wait")
        XCTAssertEqual(step(answering: true, parent: "now"), "offer a after now")
        store.update(id: 1) { $0.text = "/compact" }
        XCTAssertEqual(step(answering: true, parent: "now"), "wait")
    }

    func testTheParentIsOnlyAskedForDuringAnAnswer() {
        store.wait("a", order: 1)
        _ = outbox.step(compacting: false, answering: false, checksTurns: true) {
            XCTFail("the parent was asked for")
            return nil
        }
    }

    func testTheCheckStartsOverWhenAnotherMessageIsFirst() throws {
        store.wait("a", order: 1, attempted: true)
        let head = outbox.first
        store.remove(ids: [1])
        XCTAssertEqual(try recover(head, [.init(id: "x", clientTurn: "t1")]), "restart")
        store.wait("b", order: 2)
        XCTAssertEqual(try recover(head, []), "restart")
    }

    func testAMessageThatNeverArrivedIsSentAgain() throws {
        store.wait("a", order: 1, attempted: true)
        XCTAssertEqual(try recover(outbox.first, []), "deliver")
        XCTAssertEqual(try recover(outbox.first, [.init(id: "x", clientTurn: "other"), .init(id: "y")]), "deliver")
    }

    func testAMessageThatArrivedIsFollowedInsteadOfSentAgain() throws {
        store.wait("a", order: 1, attempted: true)
        XCTAssertEqual(try recover(outbox.first, [.init(id: "x"), .init(id: "y", clientTurn: "t1")]), "adopt y")
        XCTAssertEqual(try recover(outbox.first, [.init(id: "y", clientTurn: "t1", state: "queued")]), "adopt y")
        XCTAssertEqual(try recover(outbox.first, [.init(id: "y", clientTurn: "t1", delivered: "file")]), "adopt y")
        XCTAssertEqual(try recover(outbox.first, [.init(id: "y", clientTurn: "t1", state: "done", delivered: "message")]), "delivered y")
    }

    func testAnOfferedMessageKeepsWaitingInDictator() throws {
        store.wait("a", order: 1, attempted: true, native: .init(after: "now", turn: nil))
        XCTAssertEqual(try recover(outbox.first, [.init(id: "y", clientTurn: "t1", state: "queued", delivered: "message")]), "queued y")
        XCTAssertEqual(try recover(outbox.first, [.init(id: "y", clientTurn: "t1")]), "adopt y")
        XCTAssertEqual(try recover(outbox.first, []), "offer a after now")
    }

    func testAnOfferIsSavedBeforeItIsMade() throws {
        let record = store.wait("a", order: 1)
        store.failsToSave = true
        XCTAssertFalse(outbox.offer(record, after: "now"))
        store.failsToSave = false
        XCTAssertTrue(outbox.offer(try XCTUnwrap(store[1]), after: "later"))
        XCTAssertEqual(store[1]?.delivery?.native, .init(after: "now", turn: nil))
        XCTAssertEqual(store[1]?.delivery?.attempted, true)
    }

    func testAnAcceptedOfferKeepsItsTurn() {
        store.wait("a", order: 1, attempted: true, native: .init(after: "now", turn: nil))
        store.wait("b", order: 2)
        outbox.accept("t1", turn: "one")
        XCTAssertEqual(store[1]?.delivery?.native?.turn, "one")
        XCTAssertFalse(store.hasUnsavedRecords)
        let flushes = store.flushes
        outbox.accept("t1", turn: "one")
        outbox.accept("gone", turn: "one")
        XCTAssertEqual(store.flushes, flushes)
        outbox.accept("t2", turn: "two")
        XCTAssertNil(store[2]?.delivery?.native)
    }

    func testAMessageThatDictatorDroppedComesBackWithItsChange() {
        store.wait("a", order: 1, attempted: true, native: .init(after: "now", turn: "one", change: .init(text: "edited")))
        store.wait("b", order: 2, attempted: true, native: .init(after: "one", turn: "two", change: .init(text: nil)))
        store.wait("c", order: 3, attempted: true, native: .init(after: "two", turn: "three"))
        for id in 1...3 { outbox.returnToLocal(Int32(id)) }
        XCTAssertEqual(store.records.map(\.text), ["edited", "c"])
        XCTAssertEqual(store.records.map { $0.delivery?.native }, [nil, nil])
        XCTAssertEqual(store.records.map { $0.delivery?.attempted }, [true, true])
        XCTAssertFalse(store.hasUnsavedRecords)
    }

    func testALostConnectionKeepsTheMessageAndAnotherErrorEndsIt() {
        store.wait("a", order: 1)
        XCTAssertEqual(outbox.fail(nil, canReconnect: true), .unrelated)
        XCTAssertEqual(outbox.fail("t1", canReconnect: true), .unrelated)
        XCTAssertTrue(outbox.claim("t1"))
        XCTAssertEqual(outbox.fail("t2", canReconnect: true), .unrelated)
        XCTAssertEqual(outbox.fail("t1", canReconnect: false), .final)
        XCTAssertEqual(outbox.active, "t1")
        XCTAssertEqual(outbox.fail("t1", canReconnect: true), .retry)
        XCTAssertNil(outbox.active)
        XCTAssertNotNil(outbox.first)
    }

    func testAnErrorWhileTheStorageIsLockedKeepsTheMessage() {
        store.wait("a", order: 1)
        XCTAssertTrue(outbox.claim("t1"))
        store.isStorageAvailable = false
        XCTAssertEqual(outbox.fail("t1", canReconnect: false), .retry)
        XCTAssertNil(outbox.active)
    }

    func testAFileThatCannotBeReadWaitsAndIsReportedOnce() {
        store.wait("a", order: 1, file: "a.png")
        store.wait("b", order: 2, file: "b.png")
        XCTAssertTrue(outbox.claim("t1"))
        XCTAssertTrue(outbox.holdFiles("t1"))
        XCTAssertNil(outbox.active)
        XCTAssertEqual(step(), "wait")
        XCTAssertFalse(outbox.resumeFiles("t2"))
        XCTAssertEqual(step(), "wait")
        XCTAssertTrue(outbox.resumeFiles("t1"))
        XCTAssertFalse(outbox.resumeFiles("t1"))
        XCTAssertEqual(step(), "deliver")
        XCTAssertFalse(outbox.holdFiles("t1"), "the same files are reported once")
        outbox.reconnected()
        XCTAssertEqual(step(), "deliver")
        outbox.finish("t2")
        XCTAssertFalse(outbox.holdFiles("t1"))
        outbox.finish("t1")
        XCTAssertTrue(outbox.holdFiles("t1"))
    }

    func testAHeldFileDoesNotHoldTheNextMessage() {
        store.wait("a", order: 1, file: "a.png")
        XCTAssertTrue(outbox.holdFiles("t1"))
        store.remove(ids: [1])
        store.wait("b", order: 2)
        XCTAssertEqual(step(), "deliver")
    }
}
