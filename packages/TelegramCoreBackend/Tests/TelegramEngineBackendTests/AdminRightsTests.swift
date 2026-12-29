import LoomCore
import LoomTelegramAPI
import TelegramCore
@testable import TelegramEngineBackend
import XCTest

final class AdminRightsTests: XCTestCase {
    func testTheTableHoldsEveryRightTheCoreCanSet() {
        let core: TelegramChatAdminRightsFlags = [.all, .allChannel, .internal_groupSpecific, .canManageDirect]
        XCTAssertEqual(AdminRight.allFlags, core)
        XCTAssertEqual(AdminRight.allCases.count, 18)
        XCTAssertEqual(Set(AdminRight.allCases.map(\.name)).count, 18)
        for right in AdminRight.allCases { XCTAssertEqual(right.flag.rawValue.nonzeroBitCount, 1, right.name) }
        XCTAssertEqual(Set(AdminRight.allCases.map(\.flag.rawValue)).count, 18)
    }

    func testTheNamesTheDocumentsMayUseAreTheTableAndTheOldAlias() {
        XCTAssertEqual(LoomAppData.adminRightNames, Set(AdminRight.allCases.map(\.name)).union(["welcome"]))
        XCTAssertEqual(AdminRight(name: "welcome"), .manageWelcomeMessages)
        XCTAssertNil(AdminRight(name: "everything"))
        XCTAssertEqual(AdminRight.flags(named: ["welcome", "manageRanks", "nothing", "pinMessages"]), [.canManageWelcomeMessages, .canManageRanks, .canPinMessages])
        XCTAssertEqual(AdminRight.names(of: [.canManageLinkedPeers, .canChangeInfo, .canBeAnonymous]), ["changeInfo", "anonymous", "manageLinkedPeers"])
        XCTAssertEqual(AdminRight.value(of: nil), .null)
        XCTAssertEqual(AdminRight.value(of: [.canPostStories, .canInviteUsers]), .list(["inviteUsers", "postStories"]))
        for right in AdminRight.allCases { XCTAssertEqual(AdminRight.flags(named: AdminRight.names(of: right.flag)), right.flag) }
    }

    func testMemberErrorsKeepTheirCodes() {
        let codes: [(AddChannelMemberError, String)] = [
            (.generic, "generic"), (.restricted(nil), "restricted"), (.notMutualContact, "notMutualContact"), (.limitExceeded, "limitExceeded"),
            (.tooMuchJoined, "tooMuchJoined"), (.bot(PickerPeers.id(1)), "bot"), (.botDoesntSupportGroups, "botDoesntSupportGroups"),
            (.tooMuchBots, "tooMuchBots"), (.kicked, "kicked"),
        ]
        for (error, code) in codes { XCTAssertEqual(error.code, code) }
        XCTAssertEqual(AddChannelMemberError.kicked.code, "kicked")
    }

    func testABasicGroupsRefusalKeepsItsReason() {
        let reasons: [(AddGroupMemberError, String)] = [
            (.generic, "generic"), (.privacy(nil), "restricted"), (.notMutualContact, "notMutualContact"), (.groupFull, "limitExceeded"), (.tooManyChannels, "tooMuchJoined"),
        ]
        for (error, code) in reasons {
            XCTAssertEqual(error.channelError.code, code)
            XCTAssertEqual(AddGroupAdminError.addMemberError(error).code, code)
        }
        XCTAssertEqual(AddGroupAdminError.adminsTooMuch.code, "generic")
    }

    func testTheRightsAnOwnerHoldsAreAllOfThemExceptStayingAnonymous() {
        let all = AdminRight.allFlags.subtracting(.canBeAnonymous)
        XCTAssertEqual(AdminRight.held(by: .channel(PickerPeers.channel(1, "A", flags: [.isCreator]))), all)
        XCTAssertEqual(AdminRight.held(by: .channel(PickerPeers.channel(1, "A", group: true, flags: [.isCreator], rights: [.canPostMessages]))), all)
        XCTAssertEqual(AdminRight.held(by: .channel(PickerPeers.channel(1, "A", flags: [.isCreator], rights: [.canBeAnonymous]))), all.union(.canBeAnonymous))
        XCTAssertEqual(AdminRight.held(by: .legacyGroup(PickerPeers.group(2, "G", role: .creator(rank: nil)))), TelegramChatAdminRightsFlags.internal_groupSpecific.union(.canManageWelcomeMessages).subtracting(.canBeAnonymous))
    }

    func testAnAdminHoldsExactlyTheListedRightsAndOthersNone() {
        XCTAssertEqual(AdminRight.held(by: .channel(PickerPeers.channel(1, "A", rights: [.canPinMessages, .canBeAnonymous]))), [.canPinMessages, .canBeAnonymous])
        XCTAssertEqual(AdminRight.held(by: .legacyGroup(PickerPeers.group(2, "G", role: .admin(.init(rights: [.canBanUsers]), rank: nil)))), [.canBanUsers])
        XCTAssertEqual(AdminRight.held(by: .legacyGroup(PickerPeers.group(2, "G"))), [])
        XCTAssertEqual(AdminRight.held(by: .channel(PickerPeers.channel(1, "A"))), [])
        XCTAssertEqual(AdminRight.held(by: .user(PickerPeers.user(3, "U"))), [])
        XCTAssertTrue(AdminRight.pinMessages.isHeld(by: .channel(PickerPeers.channel(1, "A", rights: [.canPinMessages]))))
        XCTAssertFalse(AdminRight.pinMessages.isHeld(by: .channel(PickerPeers.channel(1, "A", rights: [.canEditMessages]))))
    }
}
