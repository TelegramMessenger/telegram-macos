import TelegramCore
@testable import TelegramEngineBackend
import XCTest

final class PeerAvatarRulesTests: XCTestCase {
    private func same(_ lhs: EngineRawPeer, _ rhs: EngineRawPeer, rounds: Bool = false, known: Set<EnginePeer.Id> = []) -> Bool {
        PeerAvatarRules(roundsForumAvatars: rounds, isSynthetic: { _ in false }, letters: { $0.displayLetters }).looksSame(lhs, rhs) { known.contains($0) }
    }

    func testNamesCarryThePeerItsLettersAndTheForumShape() {
        XCTAssertEqual(PeerAvatarName("peer:12").map { [$0.peerId.toInt64(), $0.letters == nil ? 1 : 0, $0.forceForum ? 1 : 0] }, [12, 1, 0])
        let full = PeerAvatarName("peer:12:letters:14.5:forum")
        XCTAssertEqual(full?.letters, 14.5)
        XCTAssertEqual(full?.forceForum, true)
        for name in ["peer:", "peer:x", "peerLook:saved", "peer:1:letters", "peer:1:letters:0", "peer:1:letters:201", "peer:1:size:4"] { XCTAssertNil(PeerAvatarName(name), name) }
    }

    func testAnAvatarIsRedrawnOnlyWhenItWouldLookDifferent() {
        XCTAssertTrue(same(PickerPeers.user(1, "Anna"), PickerPeers.user(1, "Alla")))
        XCTAssertFalse(same(PickerPeers.user(1, "Anna"), PickerPeers.user(1, "Boris")))
        XCTAssertFalse(same(PickerPeers.user(1, "Anna"), PickerPeers.user(1, "Anna", color: .preset(.red))))
        XCTAssertFalse(same(PickerPeers.user(1, nil), PickerPeers.user(1, "Anna")))
        let plain = PickerPeers.channel(2, "Team", group: true), forum = PickerPeers.channel(2, "Team", group: true, flags: [.isForum])
        XCTAssertFalse(same(plain, forum))
        XCTAssertTrue(same(plain, forum, rounds: true))
    }

    func testChannelMessagesFollowTheLinkedChannel() {
        let main = PickerPeers.id(9, Namespaces.Peer.CloudChannel)
        let before = PickerPeers.channel(3, "One", group: true, flags: [.isMonoforum], linked: main), after = PickerPeers.channel(3, "Two", group: true, flags: [.isMonoforum], linked: main)
        XCTAssertTrue(same(before, after, known: [main]))
        XCTAssertFalse(same(before, after))
    }
}
