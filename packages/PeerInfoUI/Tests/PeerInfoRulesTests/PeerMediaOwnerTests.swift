import XCTest
@testable import PeerInfoRules

final class PeerMediaOwnerTests: XCTestCase {
    private func owner(_ kind: PeerMediaOwner.Kind, own: Bool = false, bot: Bool = false, thread: Bool = false, profile: Bool = true) -> PeerMediaOwner {
        PeerMediaOwner(kind, isOwn: own, isBot: bot, isThread: thread, isProfile: profile)
    }

    private func needs(_ plan: PeerMediaQueryPlan) -> [Tab] {
        let flags: [(Tab, Bool)] = [(.gifts, plan.needsGifts), (.members, plan.needsMembers), (.commonGroups, plan.needsCommonGroups), (.stories, plan.needsStories),
                                    (.similarChannels, plan.needsSimilarChannels), (.similarBots, plan.needsSimilarBots), (.savedMessages, plan.needsSavedMessages),
                                    (.saved, plan.needsSaved), (.polls, plan.needsPolls), (.photoOrVideo, plan.needsTaggedHistory)]
        return flags.filter(\.1).map(\.0)
    }

    func testAProfileAsksOnlyForWhatItsPeerCanHave() {
        XCTAssertEqual(needs(owner(.user, own: true).queryPlan()), [.gifts, .stories])
        XCTAssertEqual(needs(owner(.user).queryPlan()), [.gifts, .commonGroups, .stories, .saved, .polls, .photoOrVideo])
        XCTAssertEqual(needs(owner(.user, bot: true).queryPlan()), [.commonGroups, .stories, .similarBots, .saved, .polls, .photoOrVideo])
        XCTAssertEqual(needs(owner(.channel).queryPlan()), [.gifts, .members, .stories, .similarChannels, .saved, .polls, .photoOrVideo])
        XCTAssertEqual(needs(owner(.group).queryPlan()), [.members, .saved, .polls, .photoOrVideo])
        XCTAssertEqual(needs(owner(.secretChat).queryPlan()), [.saved, .polls, .photoOrVideo])
    }

    func testOutsideAProfileSavedMessagesAndTheGiftsOfABotAreAskedForToo() {
        XCTAssertEqual(needs(owner(.user, own: true, profile: false).queryPlan()), [.gifts, .stories, .savedMessages, .photoOrVideo])
        XCTAssertEqual(needs(owner(.user, bot: true, profile: false).queryPlan()), [.gifts, .commonGroups, .stories, .similarBots, .saved, .polls, .photoOrVideo])
    }

    func testAThreadAsksForItsHistoryAndNotForThePeer() {
        XCTAssertEqual(needs(owner(.group, thread: true).queryPlan()), [.polls, .photoOrVideo])
        XCTAssertEqual(needs(owner(.channel, thread: true).queryPlan()), [.gifts, .polls, .photoOrVideo])
        XCTAssertEqual(needs(owner(.user, own: true, thread: true, profile: false).queryPlan()), [.gifts, .photoOrVideo])
    }

    func testAChatOpenedWithoutHistoryKeepsItsHistoryTabsQuiet() {
        XCTAssertEqual(needs(owner(.user).queryPlan(opensWithoutHistory: true)), [.gifts, .stories])
        XCTAssertEqual(needs(owner(.channel).queryPlan(opensWithoutHistory: true)), [.gifts, .members, .stories, .similarChannels])
        XCTAssertEqual(needs(owner(.user, own: true, profile: false).queryPlan(opensWithoutHistory: true)), [.gifts, .stories])
    }

    func testAProfileDoesNotAskForATabWithoutItsPage() {
        XCTAssertEqual(needs(owner(.channel).queryPlan(hasLoom: false)), [.gifts, .stories, .polls, .photoOrVideo])
        XCTAssertEqual(needs(owner(.user, bot: true).queryPlan(hasLoom: false, hasCommonGroupsPage: false)), [.stories, .polls, .photoOrVideo])
        for kind in [PeerMediaOwner.Kind.user, .group, .channel] {
            let list = owner(kind, bot: kind == .user, profile: false)
            XCTAssertEqual(list.queryPlan(hasLoom: false, hasCommonGroupsPage: false), list.queryPlan())
        }
    }

    func testThePageOfAPeerKeepsItsTabsBelowTheTitle() {
        let pages = [owner(.user, profile: false), owner(.channel, profile: false), owner(.user, own: true, profile: false), owner(.user), owner(.user, own: true)]
        XCTAssertEqual(pages.map { $0.hasRealBar(isDirectory: false) }, [true, true, true, false, false])
        XCTAssertEqual(pages.map { $0.hasRealBar(isDirectory: true) }, [false, false, true, false, false])
    }

    func testGiftsArchiveAndDirectoryBelongToAProfile() {
        XCTAssertEqual([owner(.user), owner(.channel), owner(.user, bot: true), owner(.group), owner(.secretChat), owner(.other)].map(\.hasProfileGifts), [true, true, false, false, false, false])
        XCTAssertEqual([owner(.user, own: true), owner(.user, own: true, thread: true), owner(.user), owner(.user, own: true, profile: false)].map(\.hasArchive), [true, false, false, false])
        XCTAssertEqual([owner(.user), owner(.group), owner(.channel), owner(.secretChat), owner(.other)].map(\.hasMediaDirectory), [true, true, true, false, false])
        XCTAssertEqual([owner(.user, own: true), owner(.channel, thread: true), owner(.channel, profile: false)].map(\.hasMediaDirectory), [false, false, false])
    }
}
