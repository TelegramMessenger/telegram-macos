import XCTest
import LoomAppKit; import Colors
import TelegramTheme
import Postbox
import TelegramCore
@testable import ChatListUI

final class ChatListControllerPipelineTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    private func projection(mode: PeerListMode = .plain, split: SplitViewState = .dual) -> ChatListStateProjection {
        ChatListStateProjection(PeerListState(proxySettings: .defaultSettings, connectionStatus: .online(proxyAddress: nil), splitState: split, searchState: .None, peer: nil, forumPeer: nil, mode: mode, activities: .init(activities: [:]), appear: .normal, controllerAppear: .normal, hiddenItems: .default, selectedForum: nil, stories: nil, isContacts: false, filterData: FilterData(requestTimestamp: 10), presentation: theme))
    }

    func testSelectChatListBannerPriorityAndGuards() {
        let link = ServerProvidedSuggestion.link(id: "promo", url: "https://t.me", title: .init(string: "T", entities: []), subtitle: .init(string: "S", entities: []))
        let state = projection()
        let singleState = projection(split: .single)

        XCTAssertEqual(selectChatListBanner(mode: .plain, state: state, filter: .allChats, hasLater: false, hasSuspicious: true, hasCrashReport: true, suggestions: [.gracePremium], hasMissingBalance: true, hasBirthdays: true, hasMyBirthday: false, freezeTime: 100, systemUnsupported: true, hasFolderUpdates: true, hasAuctionBids: true, isPrivateHidden: true, hiddenAddHintDismissed: false), .hiddenChatsAdd)
        XCTAssertNil(selectChatListBanner(mode: .plain, state: state, filter: .allChats, hasLater: false, hasSuspicious: true, hasCrashReport: true, suggestions: [], hasMissingBalance: false, hasBirthdays: false, hasMyBirthday: true, freezeTime: 100, systemUnsupported: false, hasFolderUpdates: false, hasAuctionBids: true, isPrivateHidden: true, hiddenAddHintDismissed: true))
        XCTAssertEqual(selectChatListBanner(mode: .plain, state: state, filter: .allChats, hasLater: false, hasSuspicious: true, hasCrashReport: true, suggestions: [.gracePremium], hasMissingBalance: true, hasBirthdays: true, hasMyBirthday: false, freezeTime: 100, systemUnsupported: true, hasFolderUpdates: true, hasAuctionBids: true, isPrivateHidden: false, hiddenAddHintDismissed: false), .auction)
        XCTAssertEqual(selectChatListBanner(mode: .plain, state: state, filter: .allChats, hasLater: false, hasSuspicious: true, hasCrashReport: true, suggestions: [.gracePremium], hasMissingBalance: true, hasBirthdays: true, hasMyBirthday: false, freezeTime: 100, systemUnsupported: false, hasFolderUpdates: true, hasAuctionBids: false, isPrivateHidden: false, hiddenAddHintDismissed: false), .suspicious)
        XCTAssertEqual(selectChatListBanner(mode: .plain, state: state, filter: .allChats, hasLater: false, hasSuspicious: false, hasCrashReport: true, suggestions: [.gracePremium], hasMissingBalance: true, hasBirthdays: true, hasMyBirthday: false, freezeTime: 100, systemUnsupported: false, hasFolderUpdates: true, hasAuctionBids: false, isPrivateHidden: false, hiddenAddHintDismissed: false), .crashReport)
        XCTAssertEqual(selectChatListBanner(mode: .plain, state: state, filter: .allChats, hasLater: false, hasSuspicious: false, hasCrashReport: false, suggestions: [.starsSubscriptionLowBalance, link, .gracePremium], hasMissingBalance: true, hasBirthdays: true, hasMyBirthday: false, freezeTime: 100, systemUnsupported: false, hasFolderUpdates: true, hasAuctionBids: false, isPrivateHidden: false, hiddenAddHintDismissed: false), .buyStars)
        XCTAssertEqual(selectChatListBanner(mode: .plain, state: state, filter: .allChats, hasLater: false, hasSuspicious: false, hasCrashReport: false, suggestions: [.gracePremium, link], hasMissingBalance: false, hasBirthdays: true, hasMyBirthday: false, freezeTime: 100, systemUnsupported: false, hasFolderUpdates: true, hasAuctionBids: false, isPrivateHidden: false, hiddenAddHintDismissed: false), .customLink(1))
        XCTAssertEqual(selectChatListBanner(mode: .plain, state: state, filter: .allChats, hasLater: false, hasSuspicious: false, hasCrashReport: false, suggestions: [.gracePremium, .setupBirthday], hasMissingBalance: false, hasBirthdays: true, hasMyBirthday: false, freezeTime: 100, systemUnsupported: false, hasFolderUpdates: true, hasAuctionBids: false, isPrivateHidden: false, hiddenAddHintDismissed: false), .grace)
        XCTAssertEqual(selectChatListBanner(mode: .plain, state: state, filter: .allChats, hasLater: false, hasSuspicious: false, hasCrashReport: false, suggestions: [.setupBirthday], hasMissingBalance: false, hasBirthdays: true, hasMyBirthday: false, freezeTime: 100, systemUnsupported: false, hasFolderUpdates: true, hasAuctionBids: false, isPrivateHidden: false, hiddenAddHintDismissed: false), .setupBirthday)
        XCTAssertEqual(selectChatListBanner(mode: .plain, state: state, filter: .allChats, hasLater: false, hasSuspicious: false, hasCrashReport: false, suggestions: [.setupBirthday], hasMissingBalance: false, hasBirthdays: true, hasMyBirthday: true, freezeTime: 100, systemUnsupported: false, hasFolderUpdates: true, hasAuctionBids: false, isPrivateHidden: false, hiddenAddHintDismissed: false), .birthdays)
        XCTAssertEqual(selectChatListBanner(mode: .plain, state: state, filter: .allChats, hasLater: true, hasSuspicious: false, hasCrashReport: false, suggestions: [.gracePremium], hasMissingBalance: false, hasBirthdays: true, hasMyBirthday: false, freezeTime: 100, systemUnsupported: false, hasFolderUpdates: true, hasAuctionBids: false, isPrivateHidden: false, hiddenAddHintDismissed: false), .frozen)
        XCTAssertEqual(selectChatListBanner(mode: .plain, state: singleState, filter: .allChats, hasLater: true, hasSuspicious: false, hasCrashReport: false, suggestions: [], hasMissingBalance: false, hasBirthdays: false, hasMyBirthday: true, freezeTime: 0, systemUnsupported: true, hasFolderUpdates: true, hasAuctionBids: false, isPrivateHidden: false, hiddenAddHintDismissed: false), .systemDeprecated)
        XCTAssertEqual(selectChatListBanner(mode: .plain, state: state, filter: .allChats, hasLater: true, hasSuspicious: false, hasCrashReport: false, suggestions: [], hasMissingBalance: false, hasBirthdays: false, hasMyBirthday: true, freezeTime: 0, systemUnsupported: true, hasFolderUpdates: true, hasAuctionBids: false, isPrivateHidden: false, hiddenAddHintDismissed: false), .sharedFolderUpdated)
    }

    func testNextChatListPageRequestAndScrollTransition() {
        let items = ChatListLoomBench.sampleItems(ChatListLoomBench.sampleUsers(3), base: 100)
        let paged = EngineChatList(items: items, groupItems: [], additionalItems: [], hasEarlier: true, hasLater: true, isLoading: false)
        let complete = EngineChatList(items: items, groupItems: [], additionalItems: [], hasEarlier: false, hasLater: false, isLoading: false)

        let bottom = nextChatListPageRequest(direction: .bottom, view: paged)
        XCTAssertEqual(bottom.index, items.first?.index)
        XCTAssertFalse(bottom.isTop)
        let top = nextChatListPageRequest(direction: .top, view: paged)
        XCTAssertEqual(top.index, items.last?.index)
        XCTAssertFalse(top.isTop)
        XCTAssertNil(nextChatListPageRequest(direction: .bottom, view: complete).index)
        XCTAssertTrue(nextChatListPageRequest(direction: .none, view: paged).isTop)

        var currentScroll: TableScrollState? = .up(true)
        let req = FilterData().request
        var appliedTop = Optional.some(req)
        appliedTop = nil
        let first = resolveChatListScrollTransition(ignoreFlags: false, layoutUpdated: false, requestTimestamp: 0, now: 10, initialAnimated: true, updateScroll: .up(true), hasLater: false, isLoading: false, filterRequest: req, currentScroll: &currentScroll, appliedTopRequest: &appliedTop)
        XCTAssertNil(currentScroll)
        XCTAssertTrue(first.animated)
        XCTAssertEqual(first.scrollToTop, true)
        XCTAssertEqual(appliedTop, req)

        let repeated = resolveChatListScrollTransition(ignoreFlags: false, layoutUpdated: false, requestTimestamp: 9.5, now: 10, initialAnimated: true, updateScroll: .up(true), hasLater: false, isLoading: false, filterRequest: req, currentScroll: &currentScroll, appliedTopRequest: &appliedTop)
        XCTAssertFalse(repeated.animated)
        XCTAssertNil(repeated.scrollToTop)

        let layout = resolveChatListScrollTransition(ignoreFlags: false, layoutUpdated: true, requestTimestamp: 0, now: 10, initialAnimated: true, updateScroll: nil, hasLater: false, isLoading: false, filterRequest: req, currentScroll: &currentScroll, appliedTopRequest: &appliedTop)
        XCTAssertFalse(layout.animated)
        XCTAssertEqual(layout.scrollToTop, false)
        XCTAssertNil(appliedTop)

        let kept = resolveChatListScrollTransition(ignoreFlags: true, layoutUpdated: false, requestTimestamp: 0, now: 10, initialAnimated: true, updateScroll: nil, hasLater: false, isLoading: false, filterRequest: req, currentScroll: &currentScroll, appliedTopRequest: &appliedTop)
        XCTAssertTrue(kept.animated)
        XCTAssertEqual(kept.scrollToTop, false)

        let cleared = resolveChatListScrollTransition(ignoreFlags: false, layoutUpdated: false, requestTimestamp: 0, now: 10, initialAnimated: true, updateScroll: nil, hasLater: false, isLoading: false, filterRequest: req, currentScroll: &currentScroll, appliedTopRequest: &appliedTop)
        XCTAssertNil(currentScroll)
        XCTAssertNil(cleared.scrollToTop)
    }
}
