import XCTest
@testable import AssistantRules

final class AssistantOutboxTests: XCTestCase {
    private var store = QueueStore()
    private lazy var outbox = AssistantOutbox(history: store)

    override func setUp() {
        super.setUp()
        store = QueueStore()
        outbox = AssistantOutbox(history: store)
    }

    private func send(_ items: [(text: String, file: String?)], typed: String? = nil, plan: Bool = false) -> [QueueRecord] {
        outbox.enqueue(items, typed: typed, plan: plan) { text, delivery, _ in store.append(text, delivery) }
    }

    func testTheLowestOrderGoesFirstWhereverItIsInTheHistory() {
        XCTAssertNil(outbox.first)
        store.append("sent")
        XCTAssertNil(outbox.first)
        let late = store.wait("late", order: 7)
        let early = store.wait("early", order: 3)
        let pair = store.wait("early, second file", order: 3)
        XCTAssertEqual(outbox.first?.token, "t3")
        XCTAssertEqual(outbox.queued.map(\.id), [early.id, pair.id, late.id])
    }

    func testAMessageGetsTheNextOrderAndItsFilesShareOneToken() {
        store.wait("waiting", order: 4)
        var firsts: [Bool] = []
        let records = outbox.enqueue([("a", "a.png"), ("b", nil)], typed: "typed", plan: true) { text, delivery, isFirst in
            firsts.append(isFirst)
            return store.append(text, delivery)
        }
        XCTAssertEqual(firsts, [true, false], "only the first one carries the reply and the quote")
        XCTAssertEqual(records.map(\.text), ["a", "b"])
        XCTAssertEqual(records.compactMap(\.delivery?.order), [5, 5])
        XCTAssertEqual(records.map { $0.delivery?.file }, ["a.png", nil])
        XCTAssertEqual(records.map { $0.delivery?.typed }, ["typed", "typed"])
        XCTAssertEqual(records.map { $0.delivery?.plan }, [true, true])
        XCTAssertEqual(Set(records.compactMap(\.delivery?.token)).count, 1)
        XCTAssertEqual(records.first?.delivery?.token, records.first?.delivery?.token.lowercased())
        XCTAssertFalse(store.hasUnsavedRecords)
        let next = send([("c", nil)])
        XCTAssertEqual(next.first?.delivery?.order, 6)
        XCTAssertNotEqual(next.first?.delivery?.token, records.first?.delivery?.token)
    }

    func testTheFirstMessageStartsAtOne() {
        XCTAssertEqual(send([("a", nil)]).first?.delivery?.order, 1)
    }

    func testAMessageThatCannotBeSavedIsNotQueued() {
        let kept = store.wait("kept", order: 1)
        store.failsToSave = true
        XCTAssertTrue(send([("a", nil), ("b", nil)]).isEmpty)
        XCTAssertEqual(store.records.map(\.id), [kept.id])
    }

    func testATemporaryChatQueuesWithoutSaving() {
        store.persistent = false
        store.failsToSave = true
        XCTAssertEqual(send([("a", nil)]).map(\.text), ["a"])
        XCTAssertEqual(store.records.count, 1)
    }

    func testBeginTakesOneBatchAtATime() {
        XCTAssertTrue(outbox.begin(online: true, compacting: false, pending: 0).isEmpty)
        XCTAssertNil(outbox.active)
        store.wait("a", order: 1, file: "a.png")
        store.wait("b", order: 1, file: "b.png")
        store.wait("c", order: 2)
        XCTAssertTrue(outbox.begin(online: false, compacting: false, pending: 0).isEmpty)
        XCTAssertTrue(outbox.begin(online: true, compacting: true, pending: 0).isEmpty)
        XCTAssertTrue(outbox.begin(online: true, compacting: false, pending: 1).isEmpty)
        XCTAssertNil(outbox.active)
        let batch = outbox.begin(online: true, compacting: false, pending: 0)
        XCTAssertEqual(batch.map(\.text), ["a", "b"])
        XCTAssertEqual(batch.map { $0.delivery?.attempted }, [true, true])
        XCTAssertEqual(outbox.active, "t1")
        XCTAssertTrue(outbox.begin(online: true, compacting: false, pending: 0).isEmpty)
        outbox.finish("t1")
        XCTAssertNil(outbox.active)
        XCTAssertEqual(outbox.first?.token, "t2")
        XCTAssertEqual(store.records.filter { $0.delivery == nil }.map(\.text), ["a", "b"])
        XCTAssertFalse(store.hasUnsavedRecords)
    }

    func testNothingIsSentBeforeTheAttemptIsSaved() {
        store.wait("a", order: 1)
        store.failsToSave = true
        XCTAssertTrue(outbox.begin(online: true, compacting: false, pending: 0).isEmpty)
        XCTAssertNil(outbox.active)
        store.failsToSave = false
        XCTAssertEqual(outbox.begin(online: true, compacting: false, pending: 0).map(\.text), ["a"])
    }

    func testOnlyTheHeadCanBeClaimedAndOnlyOnce() {
        store.wait("a", order: 1)
        store.wait("b", order: 2)
        XCTAssertFalse(outbox.claim("t2"))
        XCTAssertNil(outbox.active)
        XCTAssertTrue(outbox.claim("t1"))
        XCTAssertFalse(outbox.claim("t1"))
        outbox.release("t2")
        XCTAssertEqual(outbox.active, "t1")
        outbox.release("t1")
        XCTAssertNil(outbox.active)
    }

    func testAFinishedMessageLeavesTheOthersInTheQueue() {
        store.wait("a", order: 1)
        store.wait("b", order: 2)
        XCTAssertTrue(outbox.claim("t1"))
        outbox.finish("t2")
        XCTAssertEqual(outbox.active, "t1")
        XCTAssertEqual(outbox.queued.map(\.text), ["a"])
    }

    func testOffersFollowTheLastTurnThatIsAlreadyThere() throws {
        XCTAssertNil(outbox.nextNativeOffer(after: "now"))
        store.wait("a", order: 1, attempted: true, native: .init(after: "now", turn: "one"))
        XCTAssertNil(outbox.nextNativeOffer(after: "now"))
        let next = store.wait("b", order: 2)
        store.wait("c", order: 3)
        let offer = try XCTUnwrap(outbox.nextNativeOffer(after: "now"))
        XCTAssertEqual(offer.record.id, next.id)
        XCTAssertEqual(offer.after, "one")
    }

    func testARepeatedOfferKeepsItsPlace() throws {
        store.wait("a", order: 1, attempted: true, native: .init(after: "before", turn: nil))
        XCTAssertEqual(try XCTUnwrap(outbox.nextNativeOffer(after: "now")).after, "before")
    }

    func testNothingIsOfferedPastAMessageThatStaysHere() {
        let blockers: [(QueueStore) -> Void] = [
            { $0.wait("file", order: 1, file: "a.png") },
            { $0.wait("plan", order: 1, plan: true) },
            { $0.wait("/retry", order: 1) },
            { $0.wait("tried", order: 1, attempted: true) },
        ]
        for block in blockers {
            store = QueueStore()
            outbox = AssistantOutbox(history: store)
            block(store)
            store.wait("next", order: 2)
            XCTAssertNil(outbox.nextNativeOffer(after: "now"))
        }
    }

    func testAMessageThatIsBeingSentCannotBeDeleted() {
        let sending = store.wait("sending", order: 1)
        let offered = store.wait("offered", order: 2, attempted: true, native: .init(after: "now", turn: "two"))
        let waiting = store.wait("waiting", order: 3)
        let sent = store.append("sent")
        XCTAssertTrue(outbox.claim("t1"))
        XCTAssertEqual(outbox.removable([sending.id, offered.id, waiting.id, sent.id]), [waiting.id, sent.id])
        XCTAssertNotNil(store[offered.id]?.delivery?.native?.change)
        XCTAssertNil(store[offered.id]?.delivery?.native?.change?.text)
        XCTAssertNil(store[waiting.id]?.delivery?.native)
        outbox.release("t1")
        XCTAssertEqual(outbox.removable([sending.id]), [sending.id])
    }

    func testEditingAWaitingMessage() {
        let waiting = store.wait("waiting", order: 1)
        XCTAssertTrue(outbox.edit(waiting.id, text: "edited"))
        XCTAssertEqual(store[waiting.id]?.text, "edited")
        XCTAssertEqual(store[waiting.id]?.delivery?.typed, "edited")
        XCTAssertFalse(store.hasUnsavedRecords)
        XCTAssertTrue(outbox.edit(waiting.id, text: ""))
        XCTAssertEqual(store[waiting.id]?.text, "edited", "a message without a file can't become empty")
        let file = store.wait("caption", order: 2, file: "a.png")
        XCTAssertTrue(outbox.edit(file.id, text: ""))
        XCTAssertEqual(store[file.id]?.text, "")
    }

    func testEditingAMessageThatIsBeingSentOrIsGoneChangesNothing() {
        let sending = store.wait("sending", order: 1)
        let sent = store.append("sent")
        XCTAssertTrue(outbox.claim("t1"))
        XCTAssertTrue(outbox.edit(sending.id, text: "edited"))
        XCTAssertEqual(store[sending.id]?.text, "sending")
        XCTAssertFalse(outbox.edit(sent.id, text: "edited"))
        XCTAssertFalse(outbox.edit(99, text: "edited"))
        XCTAssertEqual(store[sent.id]?.text, "sent")
    }

    func testEditingAnOfferedMessageAsksDictatorFirst() throws {
        let offered = store.wait("offered", order: 1, attempted: true, native: .init(after: "now", turn: "one"))
        XCTAssertTrue(outbox.edit(offered.id, text: "edited"))
        XCTAssertEqual(store[offered.id]?.text, "offered")
        let change = try XCTUnwrap(store[offered.id]?.delivery?.native?.change)
        XCTAssertEqual(change.text, "edited")
        XCTAssertFalse(store.hasUnsavedRecords)
        outbox.resolveChange(offered.id, change: change, applied: true)
        XCTAssertEqual(store[offered.id]?.text, "edited")
        XCTAssertEqual(store[offered.id]?.delivery?.typed, "edited")
        XCTAssertNil(store[offered.id]?.delivery?.native?.change)
        XCTAssertFalse(store.hasUnsavedRecords)
    }

    func testARefusedChangeLeavesTheTextAndARefusedRemovalLeavesTheMessage() throws {
        let offered = store.wait("offered", order: 1, attempted: true, native: .init(after: "now", turn: "one"))
        for text in ["edited", nil] {
            XCTAssertTrue(outbox.changeNative(offered.id, text: text))
            let change = try XCTUnwrap(store[offered.id]?.delivery?.native?.change)
            outbox.resolveChange(offered.id, change: change, applied: false)
            XCTAssertEqual(store[offered.id]?.text, "offered")
            XCTAssertNil(store[offered.id]?.delivery?.native?.change)
        }
    }

    func testAnAppliedRemovalDeletesTheMessage() throws {
        let offered = store.wait("offered", order: 1, attempted: true, native: .init(after: "now", turn: "one"))
        let other = store.wait("other", order: 2)
        XCTAssertTrue(outbox.changeNative(offered.id, text: nil))
        let change = try XCTUnwrap(store[offered.id]?.delivery?.native?.change)
        outbox.resolveChange(offered.id, change: change, applied: true)
        XCTAssertEqual(store.records.map(\.id), [other.id])
        XCTAssertFalse(store.hasUnsavedRecords)
    }

    func testASecondEditSurvivesTheAnswerToTheFirst() throws {
        let offered = store.wait("offered", order: 1, attempted: true, native: .init(after: "now", turn: "one"))
        XCTAssertTrue(outbox.changeNative(offered.id, text: "first"))
        let first = try XCTUnwrap(store[offered.id]?.delivery?.native?.change)
        XCTAssertTrue(outbox.changeNative(offered.id, text: "second"))
        outbox.resolveChange(offered.id, change: first, applied: true)
        XCTAssertEqual(store[offered.id]?.text, "first")
        XCTAssertEqual(store[offered.id]?.delivery?.native?.change?.text, "second")
    }

    func testOnlyAnOfferedMessageHasAChange() {
        let waiting = store.wait("waiting", order: 1)
        XCTAssertFalse(outbox.changeNative(waiting.id, text: "edited"))
        XCTAssertFalse(outbox.changeNative(99, text: "edited"))
        XCTAssertNil(store[waiting.id]?.delivery?.native)
    }
}
