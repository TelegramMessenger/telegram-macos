@testable import ClientApp
import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class ClientPresenceTests: XCTestCase {
    private let desk = Desk()

    private func present() -> ClientPresence { ClientPresence(ask: desk.ask, wait: desk.wait) }

    func testTheUserIsThereUntil30SecondsAfterTheLastInput() {
        let presence = present()
        var seen: [Bool] = []
        let watching = presence.changes.start(next: { seen.append($0) })
        XCTAssertFalse(presence.isUsed)
        presence.activate(true)
        XCTAssertTrue(presence.isUsed)
        desk.pass(20)
        desk.input()
        desk.pass(29)
        XCTAssertTrue(presence.isUsed)
        desk.pass(2)
        XCTAssertFalse(presence.isUsed)
        desk.input()
        presence.touch()
        XCTAssertTrue(presence.isUsed)
        XCTAssertEqual(seen, [false, true, false, true])
        watching.dispose()
    }

    func testTheSystemIsAskedOnlyWhenTheAnswerCanChange() {
        let presence = present()
        presence.activate(true)
        for _ in 0 ..< 100 { presence.touch() }
        XCTAssertEqual(desk.questions, 1)
        desk.pass(20)
        desk.input()
        desk.pass(3600)
        XCTAssertFalse(presence.isUsed)
        XCTAssertEqual(desk.questions, 3)
    }

    func testAnotherWindowHasTheFocus() {
        let presence = present()
        presence.activate(true)
        presence.activate(false)
        XCTAssertFalse(presence.isUsed)
        presence.touch()
        desk.pass(60)
        XCTAssertFalse(presence.isUsed)
        XCTAssertEqual(desk.questions, 1)
    }

    func testAWindowThatOpensUnderThePointerWhileNobodyIsThereIsNotUsed() {
        let presence = present()
        desk.pass(600)
        presence.activate(true)
        presence.touch()
        XCTAssertFalse(presence.isUsed)
        desk.input()
        presence.touch()
        XCTAssertTrue(presence.isUsed)
    }

    func testOwnInputCountsWhileTheSystemDoesNotAnswer() {
        desk.isSilent = true
        let presence = present()
        presence.activate(true)
        XCTAssertFalse(presence.isUsed)
        desk.pass(1)
        XCTAssertTrue(presence.isUsed)
        presence.touch()
        desk.pass(31)
        XCTAssertTrue(presence.isUsed)
        desk.pass(31)
        XCTAssertFalse(presence.isUsed)
        presence.touch()
        desk.pass(1)
        XCTAssertTrue(presence.isUsed)
    }

    func testInputCountsWhileAnOlderAnswerIsOnItsWay() {
        let presence = present()
        desk.pass(600)
        desk.isSilent = true
        presence.activate(true)
        let older = desk.reply
        desk.isSilent = false
        desk.input()
        presence.touch()
        older?(600)
        XCTAssertTrue(presence.isUsed)
    }

    func testALateAnswerChangesNothing() {
        desk.isSilent = true
        let presence = present()
        presence.activate(true)
        presence.activate(false)
        desk.reply?(0)
        XCTAssertFalse(presence.isUsed)
    }

    func testTheWindowNeverWaitsForTheSystem() {
        let gate = DispatchSemaphore(value: 0), answered = expectation(description: "answer")
        var reads = 0
        let ask = ClientPresence.system {
            XCTAssertFalse(Thread.isMainThread)
            reads += 1
            gate.wait()
            return 7
        }
        ask {
            XCTAssertTrue(Thread.isMainThread)
            XCTAssertEqual($0, 7)
            answered.fulfill()
        }
        ask { _ in XCTFail("asked twice at once") }
        gate.signal()
        wait(for: [answered], timeout: 20)
        XCTAssertEqual(reads, 1)
    }

    func testMessagesOnScreenAreReadWhenTheUserComesBack() throws {
        let presence = present(), sample = try SampleApp(self, opensSettings: false, presence: presence)
        let friend = SamplePeers.id(3)
        try sample.settle("chats") { sample.app.screens["chats"] != nil }
        XCTAssertEqual(sample.app.screens["chats"]?.send("open", [.string("chat-\(friend.toInt64())")]), true)
        try sample.settle("chat") { rows(sample).count > 1 }
        sample.draw(5)
        XCTAssertEqual(unread(sample, from: friend), 1)

        presence.activate(true)
        try sample.settle("read") { unread(sample, from: friend) == 0 }

        presence.activate(false)
        let message = receive(sample, from: friend)
        try sample.settle("message") { rows(sample).contains(message) }
        sample.draw(5)
        XCTAssertEqual(unread(sample, from: friend), 1)

        presence.activate(true)
        try sample.settle("read again") { unread(sample, from: friend) == 0 }
    }

    private func rows(_ sample: SampleApp) -> [Int?] { sample.app.screens["history"]?.value("rows").asList?.map { $0.fields?["k"]?.asInt } ?? [] }

    private func unread(_ sample: SampleApp, from peer: PeerId) -> Int32? { first(sample.account.postbox.transaction { $0.getCombinedPeerReadState(peer)?.count ?? 0 }) }

    private func receive(_ sample: SampleApp, from peer: PeerId) -> Int? {
        let id = MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: 9000)
        let message = StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: Int32(Date().timeIntervalSince1970), flags: [.Incoming], tags: [], globalTags: [], localTags: [],
                                   forwardInfo: nil, authorId: peer, text: "Is anybody there?", attributes: [], media: [])
        return first(sample.account.postbox.transaction { transaction in
            ClientSample.keep([message], in: peer, last: id.id, unread: 1, transaction)
            return transaction.getMessage(id).map { Int($0.stableId) } ?? 0
        })
    }
}

private final class Desk {
    private final class Alarm {
        let due: TimeInterval, ring: () -> Void

        init(_ due: TimeInterval, _ ring: @escaping () -> Void) { (self.due, self.ring) = (due, ring) }
    }

    private struct Slot { weak var alarm: Alarm? }

    var isSilent = false
    private(set) var questions = 0
    private(set) var reply: ((TimeInterval) -> Void)?
    private var now = 0.0, lastInput = 0.0
    private var slots: [Slot] = []

    func input() { lastInput = now }

    func ask(_ reply: @escaping (TimeInterval) -> Void) {
        questions += 1
        self.reply = reply
        if !isSilent { reply(now - lastInput) }
    }

    func wait(_ seconds: TimeInterval, _ ring: @escaping () -> Void) -> AnyObject {
        let alarm = Alarm(now + seconds, ring)
        slots.append(Slot(alarm: alarm))
        return alarm
    }

    func pass(_ seconds: TimeInterval) {
        let end = now + seconds
        while let next = slots.compactMap(\.alarm).filter({ $0.due <= end }).min(by: { $0.due < $1.due }) {
            now = next.due
            slots.removeAll { $0.alarm == nil || $0.alarm === next }
            next.ring()
        }
        now = end
    }
}
