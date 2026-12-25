import XCTest
@testable import GroupCallScreenUI

final class GroupCallInvitingTests: XCTestCase {
    private let everyone = [GroupCallAudience.group, .channel, .conference]

    private func rights(_ change: (inout GroupCallInvitationRights) -> Void = { _ in }) -> GroupCallInvitationRights {
        var rights = GroupCallInvitationRights(hasPeer: true, canAddMembers: true, canMakeVoiceChat: true, hasAddress: true)
        change(&rights)
        return rights
    }

    func testAConferenceIsNeitherAGroupNorAChannel() {
        XCTAssertEqual(GroupCallAudience(isConference: false, isChannel: false), .group)
        XCTAssertEqual(GroupCallAudience(isConference: false, isChannel: true), .channel)
        XCTAssertEqual(GroupCallAudience(isConference: true, isChannel: false), .conference)
        XCTAssertEqual(GroupCallAudience(isConference: true, isChannel: true), .conference)
    }

    func testEveryKindOfCallHasItsOwnList() {
        XCTAssertEqual(everyone.map(\.pickerPurpose), ["groupCall.add", "groupCall.channel", "groupCall.conference"])
    }

    func testOnlyAConferenceRunsOutOfPlaces() {
        for places in [-1, 0, 1, 7] {
            XCTAssertEqual(GroupCallAudience.group.pickerLimit(freePlaces: places), 1)
            XCTAssertEqual(GroupCallAudience.channel.pickerLimit(freePlaces: places), 100)
        }
        XCTAssertEqual([-1, 0, 1, 7].map(GroupCallAudience.conference.pickerLimit), [nil, nil, 1, 7])
    }

    func testNothingIsSaidWhenNobodyWasPicked() {
        for audience in everyone { XCTAssertNil(audience.outcome(picked: 0, invited: 0)) }
    }

    func testAnInvitationFailsOnlyWhenNobodyIsCalled() {
        for audience in everyone { XCTAssertEqual(audience.outcome(picked: 3, invited: 1), .invited) }
        XCTAssertEqual(GroupCallAudience.group.outcome(picked: 1, invited: 0), .failed)
        XCTAssertEqual(GroupCallAudience.conference.outcome(picked: 2, invited: 0), .failed)
    }

    func testTheAccountIsNotOfferedToItsOwnCallEvenIfItJoinedAsAChannel() {
        for audience in [GroupCallAudience.group, .conference] {
            XCTAssertEqual(GroupCallGuests(audience: audience, account: 1).inCall([-100, 2]), [-100, 1, 2])
            XCTAssertEqual(GroupCallGuests(audience: audience, account: 1).inCall([1, 2]), [1, 2])
        }
    }

    func testSavedMessagesCanTakeTheLinkOfAChannel() {
        XCTAssertEqual(GroupCallGuests(audience: .channel, account: 1).inCall([-100, 2]), [-100, 2])
    }

    func testOnlyOtherPeopleAreCalled() {
        for audience in everyone {
            XCTAssertEqual(GroupCallGuests(audience: audience, account: 1).called(among: [3, -100, 1, 2]) { $0 > 0 }, [3, 2])
        }
    }

    func testChatsOfAChannelGetTheLinkAndNoCall() {
        XCTAssertEqual(GroupCallGuests(audience: .channel, account: 1).called(among: [-100, -200]) { $0 > 0 }, [])
        XCTAssertEqual(GroupCallAudience.channel.outcome(picked: 2, invited: 0), .invited)
    }

    func testAPublicChatWithSilentListenersHasALinkForSpeakers() {
        XCTAssertEqual(rights().links, [.listener, .speaker])
        XCTAssertEqual(rights { $0.isSupergroup = true }.links, [.listener, .speaker])
        XCTAssertEqual(rights { $0.unmutedForAll = true }.links, [.listener, .speaker])
        XCTAssertEqual(rights { $0.isSupergroup = true; $0.unmutedForAll = true }.links, [.listener])
        XCTAssertEqual(rights { $0.canMakeVoiceChat = false }.links, [.listener])
        XCTAssertEqual(rights { $0.canAddMembers = false }.links, [.listener, .speaker])
    }

    func testAPrivateChatHasOneLinkThatIsItsOwnInvitation() {
        for isSupergroup in [false, true] {
            for unmutedForAll in [false, true] {
                for canMakeVoiceChat in [false, true] {
                    let rights = rights { ($0.hasAddress, $0.isSupergroup, $0.unmutedForAll, $0.canMakeVoiceChat) = (false, isSupergroup, unmutedForAll, canMakeVoiceChat) }
                    XCTAssertEqual(rights.links, [.chat])
                }
            }
        }
    }

    func testAConferenceHasOneLinkForEveryone() {
        XCTAssertEqual(GroupCallInvitationRights().links, [.listener])
        XCTAssertEqual(GroupCallInvitationRights(unmutedForAll: true).copiedLinks(for: .conference), [.listener])
    }

    func testMembersWhoMayDoNothingCopyNoLinkOfAGroup() {
        XCTAssertEqual(rights { $0.canMakeVoiceChat = false; $0.canAddMembers = false }.copiedLinks(for: .group), [])
        XCTAssertEqual(rights { $0.canMakeVoiceChat = false }.copiedLinks(for: .group), [.listener])
        XCTAssertEqual(rights { $0.canAddMembers = false }.copiedLinks(for: .group), [.listener, .speaker])
        XCTAssertEqual(rights { $0.hasPeer = false }.copiedLinks(for: .group), [])
        XCTAssertEqual(rights { $0.hasAddress = false }.copiedLinks(for: .group), [.chat])
    }

    func testOnlyThoseWhoRunTheCallCopyLinksOfAChannel() {
        XCTAssertEqual(rights().copiedLinks(for: .channel), [.listener, .speaker])
        XCTAssertEqual(rights { $0.canMakeVoiceChat = false }.copiedLinks(for: .channel), [])
        XCTAssertEqual(rights { $0.hasAddress = false }.copiedLinks(for: .channel), [.chat])
    }

    func testAMemberIsInvitedWithoutAQuestion() {
        for mayAdd in [false, true] { XCTAssertEqual(GroupCallAdmission(isMember: true, mayAdd: mayAdd), .admitted) }
    }

    func testAStrangerIsAddedOnlyByThoseWhoMayAddAndAfterAQuestion() {
        XCTAssertNil(GroupCallAdmission(isMember: false, mayAdd: true))
        XCTAssertEqual(GroupCallAdmission(isMember: false, mayAdd: false), .refused(.notAllowed))
    }

    func testTheNamesOfTheDocumentStayTheSame() {
        XCTAssertEqual([GroupCallInviteLink.chat, .listener, .speaker].map(\.rawValue), ["chat", "listener", "speaker"])
        let refusals: [GroupCallAdmission.Refusal] = [.notAllowed, .restricted, .notMutualContact, .limitExceeded, .tooMuchJoined, .kicked, .generic]
        XCTAssertEqual(refusals.map(\.rawValue), ["notAllowed", "restricted", "notMutualContact", "limitExceeded", "tooMuchJoined", "kicked", "generic"])
    }
}
