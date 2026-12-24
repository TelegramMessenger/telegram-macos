import XCTest
import ModerationRules

final class ModerationRulesTests: XCTestCase {
    private enum OriginalRole {
        case creator
        case member
        case administrator(Bool, Bool)

        var portable: ModerationParticipantRole {
            switch self {
            case .creator: return .creator
            case .member: return .member
            case let .administrator(edit, promoted): return .administrator(canEdit: edit, promotedByAccount: promoted)
            }
        }
    }

    private struct Flags: OptionSet {
        let rawValue: UInt32
        static let readMessages = Flags(rawValue: 1 << 0)
        static let legacyMedia = Flags(rawValue: 1 << 1)
        static let sendMedia = Flags(rawValue: 1 << 2)
        static let sendText = Flags(rawValue: 1 << 3)
        static let sendPhotos = Flags(rawValue: 1 << 4)
    }

    private let bools = [false, true]

    private func originalOffer(channel: Bool, canBan: Bool, isSelf: Bool, userOrBot: Bool) -> Bool {
        guard !channel, canBan, !isSelf, userOrBot else { return false }
        return true
    }

    private func originalDecision(channel: Bool, canBan: Bool, isSelf: Bool, userOrBot: Bool, role: OriginalRole, creator: Bool) -> Bool {
        guard !channel, canBan, !isSelf, userOrBot else { return false }
        switch role {
        case .creator: return false
        case .member: return true
        case let .administrator(edit, promoted): return creator || edit || promoted
        }
    }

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
        let roles: [OriginalRole] = [.creator, .member, .administrator(false, false), .administrator(false, true), .administrator(true, false), .administrator(true, true)]
        var comparisons = 0
        for channel in bools {
            for canBan in bools {
                for isSelf in bools {
                    for userOrBot in bools {
                        let eligibility = ModerationEligibility(isChannel: channel, canBanMembers: canBan, isSelf: isSelf, isUserOrBot: userOrBot)
                        XCTAssertEqual(eligibility.mayOffer, originalOffer(channel: channel, canBan: canBan, isSelf: isSelf, userOrBot: userOrBot))
                        for role in roles {
                            for creator in bools {
                                XCTAssertEqual(eligibility.mayModerate(role.portable, accountIsCreator: creator), originalDecision(channel: channel, canBan: canBan, isSelf: isSelf, userOrBot: userOrBot, role: role, creator: creator))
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
        var comparisons = 0
        for requestedMask in UInt32(0)...31 {
            let expected = Flags(rawValue: requestedMask)
            for expectedDate in dates {
                XCTAssertEqual(check(expected, expectedDate, nil), originalRights(expected: expected, date: expectedDate, received: nil))
                comparisons += 1
                for actualMask in UInt32(0)...31 {
                    for actualDate in dates {
                        let actual = (flags: Flags(rawValue: actualMask), untilDate: actualDate)
                        XCTAssertEqual(check(expected, expectedDate, actual), originalRights(expected: expected, date: expectedDate, received: actual))
                        comparisons += 1
                    }
                }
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
}
