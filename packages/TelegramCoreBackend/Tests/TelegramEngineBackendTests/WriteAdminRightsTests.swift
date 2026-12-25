import Postbox
import TelegramCore
@testable import TelegramEngineBackend
import XCTest

final class WriteAdminRightsTests: XCTestCase {
    func testPinningFollowsTheChatRuleInEveryKindOfChat() {
        func pin(_ peer: Peer) -> Bool { LoomTelegramEngineWriteBackend.canPin(peer) }
        XCTAssertTrue(pin(PickerPeers.user(1, "U")))
        XCTAssertFalse(LoomTelegramEngineWriteBackend.canPin(nil))
        XCTAssertTrue(pin(PickerPeers.group(2, "G")))
        XCTAssertFalse(pin(PickerPeers.group(2, "G", banned: .banPinMessages)))
        XCTAssertTrue(pin(PickerPeers.group(2, "G", role: .creator(rank: nil), banned: .banPinMessages)))
        XCTAssertTrue(pin(PickerPeers.group(2, "G", role: .admin(.init(rights: []), rank: nil), banned: .banPinMessages)))
        XCTAssertTrue(pin(PickerPeers.channel(3, "S", group: true)))
        XCTAssertFalse(pin(PickerPeers.channel(3, "S", group: true, banned: .banPinMessages)))
        XCTAssertTrue(pin(PickerPeers.channel(3, "S", group: true, rights: [.canPinMessages], banned: .banPinMessages)))
        XCTAssertFalse(pin(PickerPeers.channel(4, "C")))
        XCTAssertTrue(pin(PickerPeers.channel(4, "C", rights: [.canPinMessages])))
        XCTAssertTrue(pin(PickerPeers.channel(4, "C", rights: [.canEditMessages])))
        XCTAssertFalse(pin(PickerPeers.channel(4, "C", rights: [.canPostMessages])))
        XCTAssertTrue(pin(PickerPeers.channel(4, "C", flags: [.isCreator])))
    }

    func testChangingInfoFollowsTheChatRuleAndTopicsNeedAForum() {
        func info(_ peer: Peer) -> Bool { LoomTelegramEngineWriteBackend.hasRight(.changeInfo, peer) }
        XCTAssertFalse(info(PickerPeers.user(1, "U")))
        XCTAssertTrue(info(PickerPeers.group(2, "G")))
        XCTAssertFalse(info(PickerPeers.group(2, "G", banned: .banChangeInfo)))
        XCTAssertTrue(info(PickerPeers.group(2, "G", role: .admin(.init(rights: []), rank: nil), banned: .banChangeInfo)))
        XCTAssertTrue(info(PickerPeers.channel(3, "S", group: true)))
        XCTAssertFalse(info(PickerPeers.channel(3, "S", group: true, banned: .banChangeInfo)))
        XCTAssertFalse(info(PickerPeers.channel(4, "C")))
        XCTAssertTrue(info(PickerPeers.channel(4, "C", rights: [.canChangeInfo])))
        XCTAssertTrue(info(PickerPeers.channel(4, "C", flags: [.isCreator])))
        let forum = PickerPeers.channel(5, "F", group: true, flags: [.isForum], rights: [.canManageTopics])
        XCTAssertTrue(LoomTelegramEngineWriteBackend.hasRight(.manageTopics, forum))
        XCTAssertFalse(LoomTelegramEngineWriteBackend.hasRight(.manageTopics, PickerPeers.channel(5, "F", group: true, rights: [.canManageTopics])))
        XCTAssertFalse(LoomTelegramEngineWriteBackend.hasRight(.manageTopics, PickerPeers.group(6, "B", role: .creator(rank: nil))))
    }
}
