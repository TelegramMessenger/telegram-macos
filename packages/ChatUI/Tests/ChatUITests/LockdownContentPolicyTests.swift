import XCTest
import Postbox
import TelegramCore
import TelegramMediaUtils
import LockdownMode

final class LockdownContentPolicyTests: XCTestCase {
    func testAllowRestoresContentWithoutRevealingIt() {
        XCTAssertFalse(LockdownContentPolicy.restricts(rule: .allow, trusted: false, revealed: false))
    }

    func testAskHidesOnlyUntrustedUnrevealedContent() {
        XCTAssertTrue(LockdownContentPolicy.restricts(rule: .ask, trusted: false, revealed: false))
        XCTAssertFalse(LockdownContentPolicy.restricts(rule: .ask, trusted: true, revealed: false))
        XCTAssertFalse(LockdownContentPolicy.restricts(rule: .ask, trusted: false, revealed: true))
    }

    func testNeverDoesNotHonorAPreviousReveal() {
        XCTAssertTrue(LockdownContentPolicy.restricts(rule: .never, trusted: false, revealed: true))
        XCTAssertTrue(LockdownContentPolicy.restricts(rule: .never, trusted: false, revealed: false))
        XCTAssertFalse(LockdownContentPolicy.restricts(rule: .never, trusted: true, revealed: true))
    }

    func testOutgoingIsAlwaysTrusted() {
        XCTAssertTrue(LockdownContentPolicy.decide(outgoing: true, authorIsUser: false, mutualContact: false, inContacts: false))
    }

    func testContactsAreTrustedStrangersAreNot() {
        XCTAssertTrue(LockdownContentPolicy.decide(outgoing: false, authorIsUser: true, mutualContact: false, inContacts: true))
        XCTAssertTrue(LockdownContentPolicy.decide(outgoing: false, authorIsUser: true, mutualContact: true, inContacts: false))
        XCTAssertFalse(LockdownContentPolicy.decide(outgoing: false, authorIsUser: true, mutualContact: false, inContacts: false))
    }

    func testChannelsAndBotsWithoutUserAuthorAreNotTrusted() {
        XCTAssertFalse(LockdownContentPolicy.decide(outgoing: false, authorIsUser: false, mutualContact: false, inContacts: true))
    }

    func testRevealAndContactUpdatesBumpTheGeneration() {
        let account = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(900001))
        let before = LockdownContentPolicy.generation
        LockdownContentPolicy.update(account: account, contacts: [PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(900002))])
        XCTAssertNotEqual(LockdownContentPolicy.generation, before)
        let message = MessageId(peerId: account, namespace: Namespaces.Message.Cloud, id: Int32.random(in: 1 ..< Int32.max))
        XCTAssertFalse(LockdownContentPolicy.isRevealed(message))
        let afterUpdate = LockdownContentPolicy.generation
        LockdownContentPolicy.reveal(message)
        XCTAssertTrue(LockdownContentPolicy.isRevealed(message))
        XCTAssertNotEqual(LockdownContentPolicy.generation, afterUpdate)
        let afterReveal = LockdownContentPolicy.generation
        LockdownContentPolicy.reveal(message)
        XCTAssertEqual(LockdownContentPolicy.generation, afterReveal)
    }
}
