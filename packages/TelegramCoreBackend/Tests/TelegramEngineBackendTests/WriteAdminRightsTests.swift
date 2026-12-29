import TelegramCore
@testable import TelegramEngineBackend
import XCTest

final class WriteAdminRightsTests: XCTestCase {
    func testPinningFollowsTheChatRuleInEveryKindOfChat() {
        func pin(_ peer: EnginePeer) -> Bool { LoomTelegramEngineWriteBackend.canPin(peer) }
        XCTAssertTrue(pin(.user(PickerPeers.user(1, "U"))))
        XCTAssertFalse(LoomTelegramEngineWriteBackend.canPin(nil))
        XCTAssertTrue(pin(.legacyGroup(PickerPeers.group(2, "G"))))
        XCTAssertFalse(pin(.legacyGroup(PickerPeers.group(2, "G", banned: .banPinMessages))))
        XCTAssertTrue(pin(.legacyGroup(PickerPeers.group(2, "G", role: .creator(rank: nil), banned: .banPinMessages))))
        XCTAssertTrue(pin(.legacyGroup(PickerPeers.group(2, "G", role: .admin(.init(rights: []), rank: nil), banned: .banPinMessages))))
        XCTAssertTrue(pin(.channel(PickerPeers.channel(3, "S", group: true))))
        XCTAssertFalse(pin(.channel(PickerPeers.channel(3, "S", group: true, banned: .banPinMessages))))
        XCTAssertTrue(pin(.channel(PickerPeers.channel(3, "S", group: true, rights: [.canPinMessages], banned: .banPinMessages))))
        XCTAssertFalse(pin(.channel(PickerPeers.channel(4, "C"))))
        XCTAssertTrue(pin(.channel(PickerPeers.channel(4, "C", rights: [.canPinMessages]))))
        XCTAssertTrue(pin(.channel(PickerPeers.channel(4, "C", rights: [.canEditMessages]))))
        XCTAssertFalse(pin(.channel(PickerPeers.channel(4, "C", rights: [.canPostMessages]))))
        XCTAssertTrue(pin(.channel(PickerPeers.channel(4, "C", flags: [.isCreator]))))
    }

    func testChangingInfoFollowsTheChatRuleAndTopicsNeedAForum() {
        func info(_ peer: EnginePeer) -> Bool { LoomTelegramEngineWriteBackend.hasRight(.changeInfo, peer) }
        XCTAssertFalse(info(.user(PickerPeers.user(1, "U"))))
        XCTAssertTrue(info(.legacyGroup(PickerPeers.group(2, "G"))))
        XCTAssertFalse(info(.legacyGroup(PickerPeers.group(2, "G", banned: .banChangeInfo))))
        XCTAssertTrue(info(.legacyGroup(PickerPeers.group(2, "G", role: .admin(.init(rights: []), rank: nil), banned: .banChangeInfo))))
        XCTAssertTrue(info(.channel(PickerPeers.channel(3, "S", group: true))))
        XCTAssertFalse(info(.channel(PickerPeers.channel(3, "S", group: true, banned: .banChangeInfo))))
        XCTAssertFalse(info(.channel(PickerPeers.channel(4, "C"))))
        XCTAssertTrue(info(.channel(PickerPeers.channel(4, "C", rights: [.canChangeInfo]))))
        XCTAssertTrue(info(.channel(PickerPeers.channel(4, "C", flags: [.isCreator]))))
        let forum = EnginePeer.channel(PickerPeers.channel(5, "F", group: true, flags: [.isForum], rights: [.canManageTopics]))
        XCTAssertTrue(LoomTelegramEngineWriteBackend.hasRight(.manageTopics, forum))
        XCTAssertFalse(LoomTelegramEngineWriteBackend.hasRight(.manageTopics, .channel(PickerPeers.channel(5, "F", group: true, rights: [.canManageTopics]))))
        XCTAssertFalse(LoomTelegramEngineWriteBackend.hasRight(.manageTopics, .legacyGroup(PickerPeers.group(6, "B", role: .creator(rank: nil)))))
    }
}
