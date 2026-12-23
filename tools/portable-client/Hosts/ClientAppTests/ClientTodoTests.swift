@testable import ClientApp
import Foundation
import LoomCore
import Postbox
import TelegramCore
import XCTest

final class ClientTodoTests: XCTestCase {
    private let account = SamplePeers.id(1)
    private let first = TelegramMediaTodo.Item(text: "Bread", entities: [], id: 41)
    private let second = TelegramMediaTodo.Item(text: "Milk", entities: [], id: 7)

    private func message(_ tasks: [TelegramMediaTodo.Item], completed: [Int32] = [], shared: Bool = false, forwarded: Bool = false, local: Bool = false) -> Message {
        let author = SamplePeers.user(2, "Robin"), peer = SamplePeers.user(3, "Jo")
        var peers = SimpleDictionary<PeerId, Peer>()
        peers[peer.id] = peer
        let list = TelegramMediaTodo(flags: shared ? .othersCanComplete : [], text: "Shopping", textEntities: [], items: tasks,
                                     completions: completed.map { TelegramMediaTodo.Completion(id: $0, date: 123, completedBy: peer.id) })
        let forward = forwarded ? MessageForwardInfo(author: author, source: nil, sourceMessageId: nil, date: 123, authorSignature: nil, psaType: nil, flags: []) : nil
        let id = MessageId(peerId: author.id, namespace: local ? Namespaces.Message.Local : Namespaces.Message.Cloud, id: 12)
        return Message(stableId: 1, stableVersion: 0, id: id, globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil,
                       timestamp: 123, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: forward, author: author, text: "",
                       attributes: [], media: [list], peers: peers, associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    func testOnlyToggleTheSelectedIdAndIgnoreUnknownAndDuplicateCompletions() throws {
        let source = message([first, second], completed: [7, 99, 7], shared: true)
        let list = try XCTUnwrap(ClientTodo(source))
        XCTAssertEqual(list.items.map(\.checked), [false, true])
        XCTAssertEqual(ClientTodo.change(list.items[0], in: source, account: account, premium: true), .update(completed: [41], incompleted: []))
        XCTAssertEqual(ClientTodo.change(list.items[1], in: source, account: account, premium: true), .update(completed: [], incompleted: [7]))
    }

    func testPermissionsAreCheckedOnTheCurrentMessage() throws {
        let single = message([first])
        let item = try XCTUnwrap(ClientTodo(single)?.items.first)
        XCTAssertEqual(ClientTodo.change(item, in: single, account: account, premium: true), .restricted)
        XCTAssertEqual(ClientTodo.change(item, in: single, account: SamplePeers.id(2), premium: true), .update(completed: [41], incompleted: []))
        XCTAssertEqual(ClientTodo.change(item, in: message([first], shared: true), account: account, premium: false), .premium)
        XCTAssertEqual(ClientTodo.change(item, in: message([first], shared: true, forwarded: true), account: account, premium: true), .forwarded)
        XCTAssertEqual(ClientTodo.change(item, in: message([first], shared: true, local: true), account: account, premium: true), .stale)
    }

    func testNeverToggleAnEditedRemovedOrAlreadyChangedItem() throws {
        let item = try XCTUnwrap(ClientTodo(message([first]))?.items.first)
        let edited = TelegramMediaTodo.Item(text: "Tea", entities: [], id: first.id)
        for changed in [message([second], shared: true), message([edited], shared: true), message([first], completed: [41], shared: true)] {
            XCTAssertEqual(ClientTodo.change(item, in: changed, account: account, premium: true), .stale)
        }
        XCTAssertEqual(ClientTodo.change(item, in: message([second, first], shared: true), account: account, premium: true), .update(completed: [41], incompleted: []))
    }

    func testEmptyAndAmbiguousListsHaveNoActions() {
        XCTAssertNil(ClientTodo(message([])))
        XCTAssertNil(ClientTodo(message([first, first])))
        XCTAssertNil(ClientTodo(message([TelegramMediaTodo.Item(text: "", entities: [], id: 3)])))
    }

    func testOneFailedUpdateRefreshesTheMessageOnlyAfterItsOtherUpdatesFinish() {
        let id = message([first, second]).id
        var pending = ClientTodo.Pending()
        XCTAssertTrue(pending.begin(id, item: first.id))
        XCTAssertFalse(pending.begin(id, item: first.id))
        XCTAssertTrue(pending.begin(id, item: second.id))
        XCTAssertFalse(pending.finish(id, item: first.id, failed: true))
        XCTAssertFalse(pending.begin(id, item: first.id))
        XCTAssertTrue(pending.finish(id, item: second.id, failed: false))
        XCTAssertFalse(pending.begin(id, item: second.id))
        pending.reloaded(id)
        XCTAssertTrue(pending.begin(id, item: first.id))
        XCTAssertFalse(pending.finish(id, item: first.id, failed: false))
    }

    func testRowsAndAccessibilityShareOrderAndCompletionState() throws {
        let strings = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../app/assets/Localizable.strings").standardized
        let labels = ClientLabels(try Environment(strings), account: account)
        let hidden = TelegramMediaTodo.Item(text: "Secret", entities: [MessageTextEntity(range: 0 ..< 6, type: .Spoiler)], id: 9)
        let source = message([first, second, hidden], completed: [7, 99, 7], shared: true)
        let list = try XCTUnwrap(ClientTodo(source))
        let lines = list.paragraphs(labels, message: source, side: "incoming")
        XCTAssertEqual(lines.compactMap { $0.runs.first?.text }, ["Shopping", "Group Checklist", "Bread", "Milk", "Secret", "1 of 3 completed"])
        XCTAssertTrue(lines[3].runs[0].strike)
        XCTAssertEqual(lines[3].runs.last?.text, "\nJo")
        XCTAssertTrue(lines[4].runs[0].spoiler)
        let access = try XCTUnwrap(list.accessibility(labels).fields)
        XCTAssertEqual(access["al"]?.asString, "Group Checklist Shopping")
        XCTAssertEqual(access["av"]?.asString, "1 of 3 completed, Unchecked Bread, Checked Milk, Unchecked Spoiler")
        XCTAssertEqual(access["aa"]?.asList, ["Check Bread", "Uncheck Milk", "Check Spoiler"])
    }
}
