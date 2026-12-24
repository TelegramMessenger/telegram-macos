@testable import ClientApp
import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class ClientHistoryTests: XCTestCase {
    private let mira = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(2))
    private let tomas = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(3))

    private let review = PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(7))
    private let readers = PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(77))

    private func id(_ value: Int32, in peer: PeerId) -> MessageId { MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: value) }

    private func open(_ sample: SampleApp, _ peer: PeerId) throws {
        try XCTUnwrap(sample.app.screens["chats"]).send("open", [.string("chat-\(peer.toInt64())")])
        try sample.settle("history") { sample.app.screens["history"]?.value("rows").asList?.isEmpty == false }
    }

    private func row(_ sample: SampleApp, _ id: MessageId) throws -> CGRect? {
        let stored = try XCTUnwrap(first(sample.account.postbox.transaction { $0.getMessage(id) }) ?? nil)
        let screen = try XCTUnwrap(sample.app.screens["history"]), list = try XCTUnwrap(screen.scroller)
        let rows = screen.value("rows").asList ?? [], heights = rows.map { CGFloat($0.fields?["h"]?.asInt ?? 0) }
        return rows.firstIndex { $0.fields?["k"]?.asInt == Int(stored.stableId) }.map { index in
            CGRect(x: 0, y: max(0, list.frame.height - heights.reduce(0, +)) + heights[..<index].reduce(0, +) - list.scrollOffset.y, width: list.frame.width, height: heights[index])
        }
    }

    private func isVisible(_ sample: SampleApp, _ id: MessageId) throws -> Bool {
        let height = try XCTUnwrap(sample.app.screens["history"]?.scroller?.frame.height)
        return try row(sample, id).map { $0.minY >= 0 && $0.maxY <= height } == true
    }

    private func fill(_ sample: SampleApp, _ count: Int32, _ last: String, media: [Media] = [], reply: MessageId) {
        let author = ClientSample.accounts[1].peer, group = TelegramGroup(id: readers, title: "Readers", photo: [], participantCount: 2, role: .member, membership: .Member, flags: [],
                                                                         defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 1)
        _ = first(sample.account.postbox.transaction { transaction in
            transaction.updatePeersInternal([group, author]) { $1 }
            let messages = (1 ... count).map { value in
                StoreMessage(id: self.id(value, in: self.readers), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 1_700_000_000 + value, flags: [.Incoming],
                             tags: ClientSampleChannels.tags(value == count ? media : []), globalTags: [], localTags: [], forwardInfo: nil, authorId: author.id, text: value == count ? last : "Rule \(value)",
                             attributes: value == count ? [ReplyMessageAttribute(messageId: reply, threadMessageId: nil, quote: nil, isQuote: false, innerSubject: nil)] : [], media: value == count ? media : [])
            }
            ClientSample.keep(messages, in: self.readers, last: count, transaction)
        })
    }

    func testPinIsOfferedOnlyWhereTheChatAllowsIt() throws {
        let sample = try SampleApp(self, opensSettings: false), pin = sample.app.strings.localized("Message.Context.Pin")
        func menu() -> [String] {
            let history = sample.app.screens["history"]
            if let key = history?.value("rows").asList?.last?.fields?["k"] { _ = history?.emitted?("drawnRow", [key, "menu"]) }
            sample.draw()
            return sample.app.window?.value("menu").asList?.compactMap { $0.fields?["title"]?.asString } ?? []
        }
        func offered() -> Bool {
            defer { _ = sample.app.window?.emitted?("menuClosed", []) }
            return menu().contains(pin)
        }
        func allow(_ allowed: Bool, in peer: PeerId) {
            _ = first(sample.account.postbox.transaction { transaction in
                transaction.updatePeerCachedData(peerIds: [peer]) { ($1 as? CachedUserData ?? CachedUserData()).withUpdatedCanPinMessages(allowed) }
            })
        }
        try open(sample, tomas)
        XCTAssertFalse(offered())
        allow(true, in: tomas)
        try sample.settle("menu with Pin") { offered() }
        try open(sample, mira)
        try sample.settle("menu with Pin") { menu().contains(pin) }
        allow(false, in: mira)
        sample.draw(20)
        try sample.pick(pin)
        sample.draw(20)
        XCTAssertEqual(sample.dialog, "")
        XCTAssertFalse(offered())
    }

    func testTheLineAboutAPinLeadsToTheMessageAndToTheAuthor() throws {
        let sample = try SampleApp(self, opensSettings: false), pinned = id(1, in: readers), line = id(91, in: readers)
        fill(sample, line.id, "", media: [TelegramMediaAction(action: .pinnedMessageUpdated)], reply: pinned)
        try open(sample, readers)
        try sample.settle("newest message") { (try? isVisible(sample, line)) == true }
        let history = try XCTUnwrap(sample.app.screens["history"])
        var links: [(words: String, target: String)] = []
        history.root.forEachDescendant { line in
            guard line.kind == .text, line.style.text.contains(" pinned ") else { return }
            let text = line.textRuns
            links = text.rich.runs.compactMap { run in run.link.map { ((text.string as NSString).substring(with: NSRange(location: run.location, length: run.length)), $0) } }
        }
        XCTAssertEqual(links.map(\.words), ["Sam Sample", "Rule 1"])
        history.opened?(try XCTUnwrap(links.first).target)
        try sample.settle("profile of the author") { sample.page?.value("person").fields?["title"]?.asString == "Sam Sample" }
        try sample.leave()
        XCTAssertFalse(try isVisible(sample, pinned))
        history.opened?(try XCTUnwrap(links.last).target)
        try sample.settle("pinned message") { (try? isVisible(sample, pinned)) == true }
    }

    func testAReplyToAnotherChatGoesToItsMessage() throws {
        let sample = try SampleApp(self, opensSettings: false), answer = id(4, in: readers), original = id(16, in: review)
        fill(sample, answer.id, "As agreed there", reply: original)
        try open(sample, readers)
        try sample.settle("reply") { (try? isVisible(sample, answer)) == true }
        let place = try XCTUnwrap(row(sample, answer))
        sample.app.screens["history"]?.tapped?(CGPoint(x: 70, y: place.minY + 28))
        try sample.settle("message of the other chat") { (try? isVisible(sample, original)) == true }
    }

    func testAReplyToAnotherTopicOpensThatTopic() throws {
        let sample = try SampleApp(self, opensSettings: false), forum = ClientSample.forum.id, original = id(16, in: forum), answer = id(300, in: forum), author = tomas
        _ = first(sample.account.postbox.transaction { transaction in
            _ = transaction.addMessages([StoreMessage(id: answer, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: 3, timestamp: Int32(Date().timeIntervalSince1970) - 43 * 60, flags: [.Incoming], tags: [],
                                                      globalTags: [], localTags: [], forwardInfo: nil, authorId: author, text: "As agreed there",
                                                      attributes: [ReplyMessageAttribute(messageId: original, threadMessageId: nil, quote: nil, isQuote: false, innerSubject: nil)], media: [])], location: .UpperHistoryBlock)
            for thread in [nil, 3] as [Int64?] { transaction.closeHistoryRange(peerId: forum, threadId: thread, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... Int32.max - 1) }
        })
        sample.app.main?.open(PeerAndThreadId(peerId: forum, threadId: 3))
        try sample.settle("reply") { (try? isVisible(sample, answer)) == true }
        let place = try XCTUnwrap(row(sample, answer))
        sample.app.screens["history"]?.tapped?(CGPoint(x: 70, y: place.minY + 28))
        try sample.settle("message of the other topic") { sample.history?.place.threadId == 4 && (try? isVisible(sample, original)) == true }
    }

    func testAJumpReplacesTheOneThatIsStillLoading() throws {
        let sample = try SampleApp(self, opensSettings: false), far = id(1, in: readers), near = id(215, in: readers), last = id(220, in: readers)
        fill(sample, last.id, "The end", reply: far)
        try open(sample, readers)
        try sample.settle("newest message") { (try? isVisible(sample, last)) == true }
        XCTAssertNil(try row(sample, far))
        sample.history?.reveal(far)
        sample.history?.reveal(near)
        try sample.settle("end of the loading") { sample.history?.isLoading == false }
        sample.draw()
        XCTAssertTrue(try isVisible(sample, near))
    }

    func testTheEndOfALoadedPartDoesNotRunToTheNewestMessage() throws {
        let sample = try SampleApp(self, opensSettings: false), start = id(16, in: review)
        try open(sample, review)
        sample.app.main?.open(PeerAndThreadId(peerId: review, threadId: nil), message: start)
        try sample.settle("message") { (try? isVisible(sample, start)) == true }
        let history = try XCTUnwrap(sample.app.screens["history"]), list = try XCTUnwrap(history.scroller)
        let loaded = try XCTUnwrap(history.value("rows").asList), last = try XCTUnwrap(loaded.last?.fields?["k"]?.asInt)
        XCTAssertNil(try row(sample, id(205, in: review)))
        list.scrollOffset.y = list.maxScrollOffset
        try sample.settle("later messages") { (history.value("rows").asList?.count ?? 0) > loaded.count }
        sample.draw(20)
        let rows = try XCTUnwrap(history.value("rows").asList), index = try XCTUnwrap(rows.firstIndex { $0.fields?["k"]?.asInt == last })
        let end = rows[...index].reduce(0) { $0 + CGFloat($1.fields?["h"]?.asInt ?? 0) } - list.scrollOffset.y
        XCTAssertEqual(end, list.frame.height, accuracy: 1)
    }
}
