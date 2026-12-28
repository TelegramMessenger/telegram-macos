import XCTest
import ModerationRules

final class ModerationRulesTests: XCTestCase {
    private struct Flags: OptionSet {
        let rawValue: UInt32
        static let readMessages = Flags(rawValue: 1 << 0)
        static let legacyMedia = Flags(rawValue: 1 << 1)
        static let sendMedia = Flags(rawValue: 1 << 2)
        static let sendText = Flags(rawValue: 1 << 3)
        static let sendPhotos = Flags(rawValue: 1 << 4)
    }

    private let bools = [false, true]

    private func originalRights(expected: Flags, date: Int32, received: (flags: Flags, untilDate: Int32)?) -> Bool {
        var flags = expected
        flags.remove(.sendMedia)
        flags.remove(.legacyMedia)
        guard let received else { return flags.isEmpty }
        let expectedDate = date == 0 ? Int32.max : date
        let actualDate = received.untilDate == 0 ? Int32.max : received.untilDate
        if expected.contains(.readMessages) {
            return received.flags.contains(.readMessages) && actualDate == expectedDate
        }
        return received.flags == flags && (flags.isEmpty || actualDate == expectedDate)
    }

    func testAllOfferAndAuthorizationDecisionsMatchOriginal() {
        let roles: [(target: ModerationParticipantRole, asAdmin: Bool, asCreator: Bool)] = [
            (.creator, false, false),
            (.member, true, true),
            (.administrator(canEdit: false, promotedByAccount: false), false, true),
            (.administrator(canEdit: false, promotedByAccount: true), true, true),
            (.administrator(canEdit: true, promotedByAccount: false), true, true),
            (.administrator(canEdit: true, promotedByAccount: true), true, true),
        ]
        var comparisons = 0
        for channel in bools {
            for canBan in bools {
                for isSelf in bools {
                    for userOrBot in bools {
                        let eligibility = ModerationEligibility(isChannel: channel, canBanMembers: canBan, isSelf: isSelf, isUserOrBot: userOrBot)
                        let offered = (channel, canBan, isSelf, userOrBot) == (false, true, false, true)
                        XCTAssertEqual(eligibility.mayOffer, offered)
                        for role in roles {
                            for creator in bools {
                                let expected = offered && (creator ? role.asCreator : role.asAdmin)
                                XCTAssertEqual(eligibility.mayModerate(role.target, accountIsCreator: creator), expected)
                                comparisons += 1
                            }
                        }
                    }
                }
            }
        }
        XCTAssertEqual(comparisons, 192)
    }

    func testForbiddenTargetsAndOwnersRemainForbidden() {
        let allowed = ModerationEligibility(isChannel: false, canBanMembers: true, isSelf: false, isUserOrBot: true)
        XCTAssertTrue(allowed.mayOffer)
        XCTAssertTrue(allowed.mayModerate(.member, accountIsCreator: false))
        XCTAssertFalse(allowed.mayModerate(.creator, accountIsCreator: true))
        XCTAssertFalse(allowed.mayModerate(.administrator(canEdit: false, promotedByAccount: false), accountIsCreator: false))
        XCTAssertTrue(allowed.mayModerate(.administrator(canEdit: false, promotedByAccount: true), accountIsCreator: false))
        let selfTarget = ModerationEligibility(isChannel: false, canBanMembers: true, isSelf: true, isUserOrBot: true)
        XCTAssertFalse(selfTarget.mayOffer)
        XCTAssertFalse(selfTarget.mayModerate(.member, accountIsCreator: true))
    }

    private func check(_ expected: Flags, _ untilDate: Int32, _ received: (flags: Flags, untilDate: Int32)?) -> Bool {
        ModerationRightsVerification.matches(expectedFlags: expected, expectedUntilDate: untilDate, received: received, ignoredFlags: [.sendMedia, .legacyMedia], readMessagesFlag: .readMessages)
    }

    func testEveryRightsMaskAndExpiryMatchesOriginal() {
        let dates: [Int32] = [0, 1, 2, -1, .max]
        let rights = (UInt32(0)...31).flatMap { mask in
            dates.map { (flags: Flags(rawValue: mask), untilDate: $0) }
        }
        let responses = [nil] + rights.map { Optional($0) }
        var comparisons = 0
        for (flags, date) in rights {
            for received in responses {
                XCTAssertEqual(check(flags, date, received), originalRights(expected: flags, date: date, received: received))
                comparisons += 1
            }
        }
        XCTAssertEqual(comparisons, 25760)
    }

    func testVerificationDoesNotTreatMissingOrWrongBanAsSuccess() {
        XCTAssertFalse(check(.readMessages, 0, nil))
        XCTAssertFalse(check(.readMessages, 0, (.sendText, .max)))
        XCTAssertFalse(check(.readMessages, 0, (.readMessages, 2)))
        XCTAssertTrue(check(.readMessages, 0, ([.readMessages, .sendText], .max)))
        XCTAssertFalse(check(.sendPhotos, 2, (.sendPhotos, 1)))
        XCTAssertFalse(check(.sendPhotos, 1, ([.sendPhotos, .sendText], 1)))
        XCTAssertTrue(check([.sendPhotos, .legacyMedia, .sendMedia], 2, (.sendPhotos, 2)))
        XCTAssertTrue(check([.legacyMedia, .sendMedia], 0, nil))
        XCTAssertTrue(check([], 2, ([], 1)))
    }

    func testAdministratorNeedsTheBanRightToRemoveAndAnEditableRoleToPromote() {
        let madeByMe = ModerationParticipantRole.administrator(canEdit: true, promotedByAccount: true)
        let madeByOther = ModerationParticipantRole.administrator(canEdit: false, promotedByAccount: false)
        let noBan = ModerationEligibility(isChannel: false, canBanMembers: false, isSelf: false, isUserOrBot: true)
        XCTAssertFalse(noBan.mayRemove(madeByMe, accountIsCreator: false))
        let mayBan = ModerationEligibility(isChannel: true, canBanMembers: true, isSelf: false, isUserOrBot: true)
        XCTAssertTrue(mayBan.mayRemove(madeByMe, accountIsCreator: false))
        XCTAssertFalse(mayBan.mayRemove(madeByOther, accountIsCreator: false))
        XCTAssertTrue(ModerationEligibility.mayPromote(madeByMe, canAddAdmins: true, isSelf: false, accountIsCreator: false))
        XCTAssertTrue(ModerationEligibility.mayPromote(.member, canAddAdmins: true, isSelf: false, accountIsCreator: false))
        XCTAssertFalse(ModerationEligibility.mayPromote(madeByOther, canAddAdmins: true, isSelf: false, accountIsCreator: false))
        XCTAssertFalse(ModerationEligibility.mayPromote(.creator, canAddAdmins: true, isSelf: false, accountIsCreator: true))
    }
}
