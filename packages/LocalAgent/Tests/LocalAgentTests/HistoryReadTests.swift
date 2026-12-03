import XCTest
import Postbox
import SwiftSignalKit
import TelegramCore
@testable import LocalAgent

final class HistoryReadTests: LocalAgentTestCase {
    private let passcodeGate = LocalAgentPasscodeGate(locked: false)

    override func invokeTest() {
        LocalAgentOperationAccess(gates: [passcodeGate]).perform {
            super.invokeTest()
        }
    }

    func testLockWhileHistoryIsPendingCancelsTheRead() {
        let gate = passcodeGate
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.1) {
            gate.setLocked(true)
            gate.setLocked(false)
        }
        let result = read([(0, 1), (2, 5)], patience: 5)
        XCTAssertNil(result.value)
        XCTAssertLessThan(result.took, 1)
    }

    func testLockDuringCompletenessCheckDiscardsTheRead() {
        let value = TelegramAgentEnvironment.settled(values([(0, 5)]), patience: { 3 }, timeout: 5, usable: { _ in true }, complete: { _ in
            self.passcodeGate.setLocked(true)
            self.passcodeGate.setLocked(false)
            return true
        })
        XCTAssertNil(value)
    }

    private func values(_ steps: [(after: TimeInterval, value: Int)], on queue: DispatchQueue = .global()) -> Signal<Int, NoError> {
        return Signal { subscriber in
            let cancelled = Atomic(value: false)
            for step in steps {
                queue.asyncAfter(deadline: .now() + step.after) {
                    if !cancelled.with({ $0 }) {
                        subscriber.putNext(step.value)
                    }
                }
            }
            return ActionDisposable {
                _ = cancelled.swap(true)
            }
        }
    }

    private func read(_ steps: [(after: TimeInterval, value: Int)], patience: TimeInterval, timeout: TimeInterval = 5, whole: Int = 5) -> (value: Int?, took: TimeInterval) {
        let began = Date()
        let value = TelegramAgentEnvironment.settled(values(steps), patience: { patience }, timeout: timeout, usable: { $0 >= 0 }, complete: { $0 >= whole })
        return (value, Date().timeIntervalSince(began))
    }

    func testAWholeReadIsReturnedAtOnce() {
        let result = read([(0, 5)], patience: 3)
        XCTAssertEqual(result.value, 5)
        XCTAssertLessThan(result.took, 1)
    }

    func testAPartOfTheHistoryWaitsForTheRest() {
        let result = read([(0, 1), (0.3, 5)], patience: 3)
        XCTAssertEqual(result.value, 5, "the first view had only what was stored; the rest came from the server a moment later")
        XCTAssertGreaterThan(result.took, 0.25)
        XCTAssertLessThan(result.took, 2)
    }

    func testAPartIsReturnedWhenTheRestDoesNotComeInTime() {
        let result = read([(0, 1), (4, 5)], patience: 0.4)
        XCTAssertEqual(result.value, 1)
        XCTAssertGreaterThan(result.took, 0.35)
        XCTAssertLessThan(result.took, 2, "the part is given after the patience, not after the timeout")
    }

    func testTheNewestPartIsTheOneReturned() {
        let result = read([(0, 1), (0.1, 2), (0.2, 3)], patience: 0.6)
        XCTAssertEqual(result.value, 3)
    }

    func testWithNoPatienceWhatIsStoredIsReturnedAtOnce() {
        let result = read([(0, 1), (0.3, 5)], patience: 0)
        XCTAssertEqual(result.value, 1, "offline nothing more can come, so the stored part is the answer")
        XCTAssertLessThan(result.took, 0.25)
    }

    func testNothingUsableEndsAtTheTimeout() {
        let result = read([(0, -1), (0.1, -1)], patience: 0.1, timeout: 0.6)
        XCTAssertNil(result.value)
        XCTAssertGreaterThan(result.took, 0.55)
        XCTAssertLessThan(result.took, 2)
    }

    func testAHistoryThatLoadsLateIsReturnedThen() {
        let result = read([(0, -1), (0.6, 1)], patience: 0.2)
        XCTAssertEqual(result.value, 1, "the patience is for the rest of a history, not for its first view")
        XCTAssertGreaterThan(result.took, 0.55)
        XCTAssertLessThan(result.took, 2)
    }

    func testThePatienceIsAskedOnlyWhenAPartHasToWait() {
        var asked = 0
        let whole = TelegramAgentEnvironment.settled(values([(0, 5)]), patience: {
            asked += 1
            return 1
        }, timeout: 5, usable: { $0 >= 0 }, complete: { $0 >= 5 })
        XCTAssertEqual(whole, 5)
        XCTAssertEqual(asked, 0)
        let part = TelegramAgentEnvironment.settled(values([(0, 1), (0.1, 2), (0.2, 3)]), patience: {
            asked += 1
            return 0.5
        }, timeout: 5, usable: { $0 >= 0 }, complete: { $0 >= 5 })
        XCTAssertEqual(part, 3)
        XCTAssertEqual(asked, 1)
    }

    func testOnlyAPartGivenAfterWaitingCountsAsPatienceRunOut() {
        func ranOut(_ steps: [(after: TimeInterval, value: Int)], patience: TimeInterval, timeout: TimeInterval = 5) -> Int {
            var count = 0
            _ = TelegramAgentEnvironment.settled(values(steps), patience: { patience }, timeout: timeout, usable: { $0 >= 0 }, complete: { $0 >= 5 }, ranOut: { count += 1 })
            return count
        }
        XCTAssertEqual(ranOut([(0, 1)], patience: 0.3), 1, "the rest never came")
        XCTAssertEqual(ranOut([(0, 5)], patience: 0.3), 0, "whole at once")
        XCTAssertEqual(ranOut([(0, 1), (0.1, 5)], patience: 2), 0, "the rest came in time")
        XCTAssertEqual(ranOut([(0, 1)], patience: 0), 0, "nothing was waited for")
        XCTAssertEqual(ranOut([(0, -1)], patience: 0.1, timeout: 0.3), 0, "a history that didn't load at all is a failure, not a part")
    }

    func testAHistoryThatLoadsLateStillGetsItsPatience() {
        var ranOut = 0
        let began = Date()
        let value = TelegramAgentEnvironment.settled(values([(1.0, 1), (1.1, 5)]), patience: { 0.9 }, timeout: 8, usable: { $0 >= 0 }, complete: { $0 >= 5 }, ranOut: { ranOut += 1 })
        XCTAssertEqual(value, 5, "the wait for the rest starts when the first part is in hand, not when the read began")
        XCTAssertEqual(ranOut, 0)
        XCTAssertLessThan(Date().timeIntervalSince(began), 4)
    }

    func testAWaitCutShortByTheTimeoutIsNotCountedAsPatienceRunOut() {
        var ranOut = 0
        let value = TelegramAgentEnvironment.settled(values([(0, 1)]), patience: { 6 }, timeout: 1.5, usable: { $0 >= 0 }, complete: { $0 >= 5 }, ranOut: { ranOut += 1 })
        XCTAssertEqual(value, 1)
        XCTAssertEqual(ranOut, 0, "the read ran out of time, not the chat out of patience: the next read waits for it again")
    }

    func testAChatWhoseEarlierMessagesAreInTheGroupItWasUpgradedFromIsTold() {
        let group = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(7))
        let old = PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(3))
        XCTAssertFalse(TelegramAgentEnvironment.continuesElsewhere(peers: [group, group], upgraded: false, in: group))
        XCTAssertFalse(TelegramAgentEnvironment.continuesElsewhere(peers: [], upgraded: false, in: group))
        XCTAssertTrue(TelegramAgentEnvironment.continuesElsewhere(peers: [old, group], upgraded: false, in: group), "the old group's messages are shown under the new one")
        XCTAssertTrue(TelegramAgentEnvironment.continuesElsewhere(peers: [group], upgraded: true, in: group), "the note of the upgrade is enough when none of the old messages are stored")
    }

    func testTheMessagesOfTheGroupAChatWasUpgradedFromAreNotOnItsPages() {
        let group = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(7))
        let old = PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(3))
        func index(_ id: Int32, at timestamp: Int32, in peer: PeerId) -> MessageIndex {
            return MessageIndex(id: MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: id), timestamp: timestamp)
        }
        let edge = index(500, at: 1000, in: group)
        XCTAssertTrue(TelegramAgentEnvironment.isEarlier(index(499, at: 990, in: group), than: nil, in: group))
        XCTAssertTrue(TelegramAgentEnvironment.isEarlier(index(499, at: 990, in: group), than: edge, in: group))
        XCTAssertFalse(TelegramAgentEnvironment.isEarlier(index(501, at: 1010, in: group), than: edge, in: group))
        XCTAssertFalse(TelegramAgentEnvironment.isEarlier(index(48213, at: 100, in: old), than: nil, in: group), "its number is from the old group and would name another message of this chat")
        XCTAssertFalse(TelegramAgentEnvironment.isEarlier(index(12, at: 100, in: old), than: edge, in: group), "also when its number happens to be below the place the page starts from")
        XCTAssertTrue(TelegramAgentEnvironment.isLater(index(501, at: 1010, in: group), than: nil, in: group))
        XCTAssertTrue(TelegramAgentEnvironment.isLater(index(501, at: 1010, in: group), than: edge, in: group))
        XCTAssertFalse(TelegramAgentEnvironment.isLater(index(499, at: 990, in: group), than: edge, in: group))
        XCTAssertFalse(TelegramAgentEnvironment.isLater(index(48213, at: 100, in: old), than: nil, in: group))
        XCTAssertFalse(TelegramAgentEnvironment.isLater(index(48213, at: 100, in: old), than: edge, in: group))
    }

    func testTheEndOfADayIsAMessageOfThisChatWrittenAfterThatDay() {
        let group = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(7))
        let old = PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(3))
        let own = MessageId(peerId: group, namespace: Namespaces.Message.Cloud, id: 40)
        let earlier = MessageId(peerId: old, namespace: Namespaces.Message.Cloud, id: 48213)
        XCTAssertEqual(TelegramAgentEnvironment.dayEdge(own, sentAt: 2000, after: 1000, in: group), .message(40))
        XCTAssertEqual(TelegramAgentEnvironment.dayEdge(own, sentAt: nil, after: 1000, in: group), .message(40), "a message of this chat whose time isn't known is taken as before")
        XCTAssertEqual(TelegramAgentEnvironment.dayEdge(own, sentAt: 1000, after: 1000, in: group), .unknown, "Telegram answers with the nearest message when nothing was written after that day; reading before it would drop the day's last message")
        XCTAssertEqual(TelegramAgentEnvironment.dayEdge(own, sentAt: 900, after: 1000, in: group), .unknown)
        XCTAssertEqual(TelegramAgentEnvironment.dayEdge(earlier, sentAt: 2000, after: 1000, in: group), .elsewhere, "the first message after that day is in the old group, so the day is there too")
        XCTAssertEqual(TelegramAgentEnvironment.dayEdge(earlier, sentAt: nil, after: 1000, in: group), .unknown, "without its time it may as well be the old group's last message, written before that day")
        XCTAssertEqual(TelegramAgentEnvironment.dayEdge(earlier, sentAt: 900, after: 1000, in: group), .unknown)
        XCTAssertEqual(TelegramAgentEnvironment.dayEdge(MessageId(peerId: group, namespace: Namespaces.Message.Local, id: 3), sentAt: 2000, after: 1000, in: group), .unknown, "an unsent message has no number to read before")
    }

    func testAReadThatHadNoTimeLeftToWaitIsNotCountedAsPatienceRunOut() {
        var ranOut = 0
        let value = TelegramAgentEnvironment.settled(values([(0, 1)]), patience: { 5 }, timeout: 0.3, usable: { $0 >= 0 }, complete: { _ in
            Thread.sleep(forTimeInterval: 0.5)
            return false
        }, ranOut: { ranOut += 1 })
        XCTAssertEqual(value, 1)
        XCTAssertEqual(ranOut, 0, "the check alone used up the time, so the chat was never waited for and keeps its patience")
    }

    func testAReadWhoseValuesKeepChangingEndsAtTheTimeout() {
        let later = ValuePipe<Int>()
        let signal = Signal<Int, NoError> { subscriber in
            subscriber.putNext(1)
            return later.signal().start(next: { subscriber.putNext($0) })
        }
        let began = Date()
        var next = 1
        var unsettled = 0
        let value = TelegramAgentEnvironment.settled(signal, patience: { 3 }, timeout: 0.4, usable: { _ in true }, complete: { _ in
            if Date().timeIntervalSince(began) < 4 {
                next += 1
                later.putNext(next)
                Thread.sleep(forTimeInterval: 0.01)
            }
            return true
        }, unsettled: { unsettled += 1 })
        XCTAssertNotNil(value)
        XCTAssertLessThan(Date().timeIntervalSince(began), 2, "a chat that changes on every check is still answered when the time is up")
        XCTAssertEqual(unsettled, 1, "what is given was checked against a state that had already changed, so it isn't known to be whole")
        let calm = TelegramAgentEnvironment.settled(values([(0, 5)]), patience: { 3 }, timeout: 5, usable: { $0 >= 0 }, complete: { $0 >= 5 }, unsettled: { unsettled += 1 })
        XCTAssertEqual(calm, 5)
        XCTAssertEqual(unsettled, 1, "a read that settled says nothing")
    }

    func testAnUnknownSetOfUnloadedPartsIsNotTakenForNone() {
        XCTAssertFalse(TelegramAgentEnvironment.historyIsWhole(found: 3, limit: 10, holes: nil, below: 50), "Telegram didn't say what is unloaded, so three messages aren't known to be all")
        XCTAssertFalse(TelegramAgentEnvironment.historyIsWhole(found: 3, limit: 10, holes: nil, below: nil))
        XCTAssertFalse(TelegramAgentEnvironment.historyIsWhole(found: 3, limit: 10, holes: nil, above: 50))
        XCTAssertFalse(TelegramAgentEnvironment.historyIsWhole(found: 3, limit: 10, holes: nil, above: nil))
        XCTAssertTrue(TelegramAgentEnvironment.historyIsWhole(found: 10, limit: 10, holes: nil, below: 50), "a full page needs no answer about the rest")
        XCTAssertTrue(TelegramAgentEnvironment.historyIsWhole(found: 10, limit: 10, holes: nil, above: 50))
        XCTAssertFalse(TelegramAgentEnvironment.surroundingsAreWhole(of: 5, in: [4, 5, 6], count: 3, holes: nil))
        XCTAssertTrue(TelegramAgentEnvironment.surroundingsAreWhole(of: 5, in: [4, 5, 6], count: 3, holes: IndexSet()))
    }

    func testAChatThatIsRestingIsStillWaitedForBriefly() {
        XCTAssertEqual(TelegramAgentEnvironment.patience(online: true, rested: true), TelegramAgentEnvironment.historyPatience)
        XCTAssertEqual(TelegramAgentEnvironment.patience(online: true, rested: false), TelegramAgentEnvironment.restingPatience, "a short wait, so a read during the rest isn't cut without a chance to load")
        XCTAssertGreaterThan(TelegramAgentEnvironment.restingPatience, 0)
        XCTAssertLessThan(TelegramAgentEnvironment.restingPatience, TelegramAgentEnvironment.historyPatience)
        XCTAssertEqual(TelegramAgentEnvironment.patience(online: false, rested: true), 0)
        XCTAssertEqual(TelegramAgentEnvironment.patience(online: false, rested: false), 0)

        let patience = LocalAgentReadPatience(rest: 600)
        let start = Date(timeIntervalSince1970: 1_000_000)
        patience.ranOut("1:1:0", now: start)
        patience.ranOut("1:1:0", now: start.addingTimeInterval(400))
        XCTAssertTrue(patience.allows("1:1:0", now: start.addingTimeInterval(600)), "a short wait that ran out during the rest doesn't start the rest again")
    }

    func testTheSameChatInAnotherAccountKeepsItsOwnPatience() {
        let peer = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(7))
        XCTAssertNotEqual(TelegramAgentEnvironment.patienceKey(account: 1, peer, topic: nil), TelegramAgentEnvironment.patienceKey(account: 2, peer, topic: nil))
        XCTAssertNotEqual(TelegramAgentEnvironment.patienceKey(account: 1, peer, topic: nil), TelegramAgentEnvironment.patienceKey(account: 1, peer, topic: 5))
        XCTAssertEqual(TelegramAgentEnvironment.patienceKey(account: 1, peer, topic: 5), TelegramAgentEnvironment.patienceKey(account: 1, peer, topic: 5))
    }

    func testAChatWhoseRestDidNotComeIsNotWaitedForAgainForAWhile() {
        let patience = LocalAgentReadPatience(rest: 600)
        let start = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertTrue(patience.allows("1:0", now: start))
        patience.ranOut("1:0", now: start)
        XCTAssertFalse(patience.allows("1:0", now: start.addingTimeInterval(1)), "the next read of that chat answers at once with what is stored")
        XCTAssertFalse(patience.allows("1:0", now: start.addingTimeInterval(599)))
        XCTAssertTrue(patience.allows("2:0", now: start.addingTimeInterval(1)), "another chat is still waited for")
        XCTAssertTrue(patience.allows("1:7", now: start.addingTimeInterval(1)), "and so is another topic of the same chat")
        XCTAssertTrue(patience.allows("1:0", now: start.addingTimeInterval(600)), "after ten minutes it gets another try")
        XCTAssertEqual(patience.count, 0)
        patience.ranOut("1:0", now: start)
        XCTAssertTrue(patience.allows("1:0", now: start.addingTimeInterval(-30)), "a clock set back doesn't hold a chat forever")
        for index in 0 ..< 2000 {
            patience.ranOut("chat \(index)", now: start.addingTimeInterval(Double(index) / 1000))
        }
        XCTAssertLessThanOrEqual(patience.count, LocalAgentReadPatience.remembered)
        XCTAssertFalse(patience.allows("chat 1999", now: start.addingTimeInterval(3)))
    }

    func testAPartThatGrewWhileItWasBeingCheckedIsNotGivenAsTheWholeRead() {
        let later = ValuePipe<Int>()
        let signal = Signal<Int, NoError> { subscriber in
            subscriber.putNext(1)
            return later.signal().start(next: { subscriber.putNext($0) })
        }
        var checked: [Int] = []
        let value = TelegramAgentEnvironment.settled(signal, patience: { 3 }, timeout: 5, usable: { _ in true }, complete: { value in
            checked.append(value)
            if checked.count == 1 {
                later.putNext(5)
            }
            return true
        })
        XCTAssertEqual(value, 5, "the rest was stored between taking the part and asking what is still unloaded, so nothing looked missing below one message")
        XCTAssertEqual(checked, [1, 5])
    }

    func testAnUnsentMessageIsPlacedByItsTimeAndNotByItsNumber() {
        let peer = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(7))
        func index(_ id: Int32, at timestamp: Int32, sent: Bool = true) -> MessageIndex {
            return MessageIndex(id: MessageId(peerId: peer, namespace: sent ? Namespaces.Message.Cloud : Namespaces.Message.Local, id: id), timestamp: timestamp)
        }
        let edge = index(500, at: 1000)
        XCTAssertTrue(TelegramAgentEnvironment.isEarlier(index(499, at: 990), than: edge))
        XCTAssertFalse(TelegramAgentEnvironment.isEarlier(index(500, at: 1000), than: edge))
        XCTAssertFalse(TelegramAgentEnvironment.isEarlier(index(501, at: 1010), than: edge))
        XCTAssertFalse(TelegramAgentEnvironment.isEarlier(index(3, at: 2000, sent: false), than: edge), "it was written after that message; only its number is small")
        XCTAssertTrue(TelegramAgentEnvironment.isEarlier(index(3, at: 900, sent: false), than: edge), "one that failed long ago belongs to the older page")
        XCTAssertTrue(TelegramAgentEnvironment.isEarlier(index(3, at: 2000, sent: false), than: nil))

        XCTAssertTrue(TelegramAgentEnvironment.isLater(index(501, at: 1010), than: edge))
        XCTAssertFalse(TelegramAgentEnvironment.isLater(index(500, at: 1000), than: edge))
        XCTAssertFalse(TelegramAgentEnvironment.isLater(index(499, at: 990), than: edge))
        XCTAssertTrue(TelegramAgentEnvironment.isLater(index(3, at: 2000, sent: false), than: edge), "a message still being sent is the newest one, though its number is below every sent one")
        XCTAssertFalse(TelegramAgentEnvironment.isLater(index(3, at: 900, sent: false), than: edge))
        XCTAssertTrue(TelegramAgentEnvironment.isLater(index(1, at: 1), than: nil))
    }

    func testAMessageNumberFromAnotherChatIsNotUsedInThisOne() {
        let group = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(9))
        let former = PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(4))
        XCTAssertEqual(TelegramAgentEnvironment.number(of: MessageId(peerId: group, namespace: Namespaces.Message.Cloud, id: 77), in: group), 77)
        XCTAssertNil(TelegramAgentEnvironment.number(of: MessageId(peerId: former, namespace: Namespaces.Message.Cloud, id: 77), in: group), "the day lies before the group was upgraded: message 77 of the group it was is not message 77 of this one")
        XCTAssertNil(TelegramAgentEnvironment.number(of: MessageId(peerId: group, namespace: Namespaces.Message.Local, id: 77), in: group))
    }

    func testTheCheckMayUseTheQueueTheValuesArriveOn() {
        let queue = DispatchQueue(label: "HistoryReadTests.values")
        let began = Date()
        let value = TelegramAgentEnvironment.settled(values([(0, 1), (0.2, 5)], on: queue), patience: { 3 }, timeout: 5, usable: { $0 >= 0 }, complete: { value in
            queue.sync { value >= 5 }
        })
        XCTAssertEqual(value, 5, "the check reads the database, which answers on the queue the views come from")
        XCTAssertLessThan(Date().timeIntervalSince(began), 2)
    }

    func testAShortReadIsWholeOnlyWhenNothingUnloadedLiesBelowIt() {
        let below = IndexSet(integersIn: 1 ... 499)
        XCTAssertFalse(TelegramAgentEnvironment.historyIsWhole(found: 1, limit: 20, holes: below, below: 500), "only the newest message is stored")
        XCTAssertTrue(TelegramAgentEnvironment.historyIsWhole(found: 20, limit: 20, holes: below, below: 481), "enough was read, what lies further down doesn't matter")
        XCTAssertTrue(TelegramAgentEnvironment.historyIsWhole(found: 3, limit: 20, holes: IndexSet(), below: 500), "a chat with three messages")
        XCTAssertTrue(TelegramAgentEnvironment.historyIsWhole(found: 3, limit: 20, holes: IndexSet(integersIn: 600 ... 700), below: 500), "a gap above what was read")
        XCTAssertFalse(TelegramAgentEnvironment.historyIsWhole(found: 3, limit: 20, holes: IndexSet(integersIn: 100 ... 200), below: 500), "a gap further down is still a gap")
        XCTAssertFalse(TelegramAgentEnvironment.historyIsWhole(found: 0, limit: 20, holes: below, below: nil))
        XCTAssertTrue(TelegramAgentEnvironment.historyIsWhole(found: 0, limit: 20, holes: IndexSet(), below: nil), "an empty chat")
        XCTAssertTrue(TelegramAgentEnvironment.historyIsWhole(found: 1, limit: 20, holes: IndexSet(integer: 1), below: 1), "nothing comes before the first message")
    }

    func testTheMessagesAroundOneAreWholeOnlyWhenBothSidesAre() {
        func whole(_ id: Int32, _ stored: [Int32], _ holes: IndexSet) -> Bool {
            return TelegramAgentEnvironment.surroundingsAreWhole(of: id, in: stored, count: 3, holes: holes)
        }
        let everything = IndexSet(integersIn: 1 ... 900)
        XCTAssertFalse(whole(500, [901, 902, 903], everything), "a search result from long ago lies in a part of the chat that was never loaded, so the view shows only the newest messages, far from it")
        XCTAssertTrue(whole(500, [901, 902, 903], IndexSet()), "nothing is left to load, so a message that isn't shown will not come")
        XCTAssertFalse(whole(500, [500], IndexSet(integersIn: 1 ... 499).union(IndexSet(integersIn: 501 ... 900))), "stored alone, with nothing loaded on either side")
        XCTAssertTrue(whole(500, [497, 498, 499, 500, 501, 502, 503], everything), "three on each side are there, whatever lies further out")
        XCTAssertFalse(whole(500, [497, 498, 499, 500, 501], IndexSet(integersIn: 502 ... 900)), "the later side is still short")
        XCTAssertFalse(whole(500, [499, 500, 501, 502, 503], IndexSet(integersIn: 1 ... 498)), "the earlier side is still short")
        XCTAssertTrue(whole(500, [497, 498, 499, 500, 501], IndexSet(integersIn: 1 ... 400)), "the chat ends one message later, and what is unloaded lies below what was read")
        XCTAssertTrue(whole(1, [1, 2, 3], IndexSet()), "the first message of a short chat")
    }

    func testAReadTowardsNewerMessagesIsWholeOnlyWhenNothingUnloadedLiesAboveIt() {
        let above = IndexSet(integersIn: 501 ... 900)
        XCTAssertFalse(TelegramAgentEnvironment.historyIsWhole(found: 2, limit: 20, holes: above, above: 500))
        XCTAssertTrue(TelegramAgentEnvironment.historyIsWhole(found: 20, limit: 20, holes: above, above: 500))
        XCTAssertTrue(TelegramAgentEnvironment.historyIsWhole(found: 2, limit: 20, holes: IndexSet(integersIn: 1 ... 100), above: 500), "a gap below what was read")
        XCTAssertFalse(TelegramAgentEnvironment.historyIsWhole(found: 0, limit: 20, holes: above, above: nil))
        XCTAssertTrue(TelegramAgentEnvironment.historyIsWhole(found: 0, limit: 20, holes: IndexSet(), above: nil))
    }
}
