import LoomCore
import LoomTelegramAPI
import Postbox
import TelegramCore
@testable import TelegramEngineBackend
import XCTest

final class PickerAdminRightsTests: XCTestCase {
    func testABotRequestWantsTheRightsOfOrdinaryGroupsAndOwnersToo() {
        let ask = TelegramChatAdminRights(rights: [.canPinMessages, .canBanUsers])
        let request = ReplyMarkupButtonRequestPeerType.group(.init(isCreator: false, hasUsername: nil, isForum: nil, botParticipant: false, userAdminRights: ask, botAdminRights: nil))
        func matches(_ peer: Peer) -> Bool { PeerPickerRules.matchesBotRequest(peer, request) }
        XCTAssertTrue(matches(PickerPeers.group(1, "G", role: .creator(rank: nil))))
        XCTAssertTrue(matches(PickerPeers.group(1, "G", role: .admin(.init(rights: [.canPinMessages, .canBanUsers, .canChangeInfo]), rank: nil))))
        XCTAssertFalse(matches(PickerPeers.group(1, "G", role: .admin(.init(rights: [.canBanUsers]), rank: nil))))
        XCTAssertFalse(matches(PickerPeers.group(1, "G")))
        XCTAssertTrue(matches(PickerPeers.channel(2, "S", group: true, flags: [.isCreator])))
        XCTAssertTrue(matches(PickerPeers.channel(2, "S", group: true, rights: [.canPinMessages, .canBanUsers])))
        XCTAssertFalse(matches(PickerPeers.channel(2, "S", group: true, rights: [.canPinMessages])))
        XCTAssertFalse(matches(PickerPeers.channel(2, "S", group: true)))
    }

    func testAChannelRequestKeepsTheOwnerAndTheRequiredAnonymity() {
        func channel(_ rights: TelegramChatAdminRightsFlags) -> ReplyMarkupButtonRequestPeerType {
            .channel(.init(isCreator: false, hasUsername: nil, userAdminRights: .init(rights: rights), botAdminRights: nil))
        }
        let owner = PickerPeers.channel(1, "C", flags: [.isCreator])
        XCTAssertTrue(PeerPickerRules.matchesBotRequest(owner, channel([.canPostMessages, .canDeleteMessages])))
        XCTAssertFalse(PeerPickerRules.matchesBotRequest(owner, channel([.canBeAnonymous])))
        XCTAssertTrue(PeerPickerRules.matchesBotRequest(PickerPeers.channel(1, "C", flags: [.isCreator], rights: [.canBeAnonymous]), channel([.canBeAnonymous])))
    }

    func testTheRequirementTextsAskForGroupWordsOnlyForGroupsAndShowTheWelcomeRight() {
        var asked: [Bool] = []
        let rights = TelegramChatAdminRights(rights: [.canChangeInfo, .canManageWelcomeMessages, .canManageRanks, .canManageLinkedPeers, .canPinMessages])
        func record(_ request: ReplyMarkupButtonRequestPeerType) -> Value? {
            let needs = PeerPickerRules.botRequirements(request) { flags, isGroup in
                asked.append(isGroup)
                return "\(flags.rawValue)"
            }
            guard case let .record(record) = needs.record else { return nil }
            return record["adminRights"]
        }
        let group = record(.group(.init(isCreator: false, hasUsername: nil, isForum: nil, botParticipant: false, userAdminRights: rights, botAdminRights: nil)))
        XCTAssertEqual(group, .list([TelegramChatAdminRightsFlags.canChangeInfo, .canManageWelcomeMessages, .canPinMessages].map { .string("\($0.rawValue)") }))
        XCTAssertEqual(asked, [true, true, true])
        asked = []
        let channel = record(.channel(.init(isCreator: false, hasUsername: nil, userAdminRights: rights, botAdminRights: rights)))
        XCTAssertEqual(channel, .list([TelegramChatAdminRightsFlags.canChangeInfo, .canManageWelcomeMessages, .canPinMessages].map { .string("\($0.rawValue)") }))
        XCTAssertEqual(asked, [false, false, false])
    }

    func testPickersThatCheckInvitingUseTheSameRuleForEveryKindOfChat() {
        let picker: PeerPickerSettings = [.channels, .groups, .checkInvite]
        XCTAssertTrue(picker.allows(PickerPeers.group(1, "G"), exclude: []))
        XCTAssertFalse(picker.allows(PickerPeers.group(1, "G", banned: .banAddMembers), exclude: []))
        XCTAssertTrue(picker.allows(PickerPeers.group(1, "G", role: .creator(rank: nil), banned: .banAddMembers), exclude: []))
        XCTAssertTrue(picker.allows(PickerPeers.channel(2, "S", group: true), exclude: []))
        XCTAssertFalse(picker.allows(PickerPeers.channel(2, "S", group: true, banned: .banAddMembers), exclude: []))
        XCTAssertTrue(picker.allows(PickerPeers.channel(3, "C", rights: [.canInviteUsers]), exclude: []))
        XCTAssertFalse(picker.allows(PickerPeers.channel(3, "C", rights: [.canPostMessages]), exclude: []))
    }
}
