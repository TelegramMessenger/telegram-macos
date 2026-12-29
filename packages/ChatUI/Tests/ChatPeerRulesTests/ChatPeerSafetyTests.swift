import Foundation
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import ChatPeerRules

final class ChatPeerSafetyTests: XCTestCase {
    private let person = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1))
    private let group = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(2))
    private var requests: [String] = []

    private func safety(blockAnswer: Signal<Bool, NoError> = .single(true)) -> ChatPeerSafety {
        ChatPeerSafety(blocks: { self.requests.append("block \(self.name($0))"); return blockAnswer }, reports: { self.requests.append("report \(self.name($0))"); return .single(Void()) },
                       removes: { self.requests.append("remove \(self.name($0))\($1 ? " as spam" : "")"); return .single(Void()) })
    }

    private func name(_ id: EnginePeer.Id) -> String { id == person ? "person" : "group" }

    private func finishes<T>(_ signal: Signal<T, NoError>) -> Bool {
        let done = expectation(description: "completed")
        let disposable = signal.start(completed: { done.fulfill() })
        defer { disposable.dispose() }
        return XCTWaiter.wait(for: [done], timeout: 0.2) == .completed
    }

    func testDeletingReportsWithTheChatInsteadOfTwice() {
        let expected: [(report: Bool, delete: Bool, requests: [String])] = [
            (false, false, ["block person"]), (true, false, ["block person", "report person"]),
            (false, true, ["block person", "remove group"]), (true, true, ["block person", "remove group as spam"]),
        ]
        for item in expected {
            requests = []
            XCTAssertTrue(finishes(safety().block(person, in: group, report: item.report, deleteChat: item.delete)))
            XCTAssertEqual(requests, item.requests)
        }
    }

    func testTheChatStaysUntilThePersonIsBlocked() {
        for answer in [Signal<Bool, NoError>.never(), .single(false)] {
            requests = []
            _ = safety(blockAnswer: answer).block(person, in: person, report: true, deleteChat: true).start(next: { XCTFail() })
            XCTAssertEqual(requests, ["block person"])
        }
    }

    func testSpamIsReportedBeforeTheChatIsDeleted() {
        XCTAssertTrue(finishes(safety().reportSpam(group)))
        XCTAssertEqual(requests, ["report group", "remove group as spam"])
        requests = []
        XCTAssertTrue(finishes(safety().reportSpam(person)))
        XCTAssertEqual(requests, ["report person", "block person", "remove person as spam"])
    }

    func testTheAnswerThatClosesTheChatIsKeptWhenItArrivesBeforeTheReportEnds() {
        let removal = Signal<Void, NoError> { subscriber in
            let answered = DispatchSemaphore(value: 0)
            DispatchQueue.global().async { subscriber.putNext(Void()); subscriber.putCompletion(); answered.signal() }
            answered.wait()
            return EmptyDisposable
        }
        for chat in [group, person] {
            let closes = expectation(description: "closes the chat")
            XCTAssertTrue(finishes(ChatPeerSafety(blocks: { _ in .single(true) }, reports: { _ in .single(Void()) }, removes: { _, _ in removal }).reportSpam(chat) |> beforeNext { closes.fulfill() }))
            wait(for: [closes], timeout: 0)
        }
    }

    func testAnUnarchivedChatKeepsTheDetailsOfPeopleOnly() {
        let status = PeerStatusSettings(flags: [.autoArchived, .canBlock, .canReport, .canAddContact], requestChatTitle: "Chat", registrationDate: "1.2020")
        let user = unarchived(CachedUserData().withUpdatedPeerStatusSettings(status)) as? CachedUserData
        let channel = unarchived(CachedChannelData().withUpdatedPeerStatusSettings(status)) as? CachedChannelData
        let basic = unarchived(CachedGroupData().withUpdatedPeerStatusSettings(status)) as? CachedGroupData
        XCTAssertEqual(user?.peerStatusSettings, PeerStatusSettings(flags: [.canAddContact], requestChatTitle: "Chat", registrationDate: "1.2020"))
        XCTAssertEqual(channel?.peerStatusSettings, PeerStatusSettings(flags: [.canAddContact]))
        XCTAssertEqual(basic?.peerStatusSettings, PeerStatusSettings(flags: [.canAddContact]))
        XCTAssertNil(unarchived(nil))
    }

    func testTheBarGetsNamesOfFlagsAndNoTexts() throws {
        let status = PeerStatusSettings(flags: [.canReport, .canBlock, .autoArchived], requestChatTitle: "Chat", botInviterId: person)
        let facts = try JSONSerialization.jsonObject(with: JSONEncoder().encode(ChatPeerStatusFacts(status, addable: true))) as? NSDictionary
        XCTAssertEqual(facts, ["flags": ["report", "block", "archived"], "addable": true, "inviter": true, "requestTitle": true, "requestDate": false])
    }

    func testThePersonWhoInvitedMeToABotCanBeReportedAndBlocked() {
        let status = PeerStatusSettings(flags: [.canReport, .canBlock, .canAddContact])
        XCTAssertEqual(status.invitedBotActions(allowsBlock: true), [.canReport, .canBlock])
        XCTAssertEqual(status.invitedBotActions(allowsBlock: false), [.canReport])
        XCTAssertEqual(PeerStatusSettings(flags: [.canAddContact]).invitedBotActions(allowsBlock: true), [])
    }
}
