import XCTest
@testable import ChatListUI

final class MainTabOrderTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite: String!

    override func setUp() {
        super.setUp()
        suite = "MainTabOrderTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    func testDefaultOrderPutsNewsAfterChats() {
        XCTAssertEqual(MainTabOrder(defaults: defaults).tabs, [.contacts, .calls, .chats, .news, .settings])
    }

    func testSavedOrderWithoutNewsGetsNewsRightAfterChats() {
        defaults.set(["settings", "chats", "calls", "contacts"], forKey: MainTabOrder.defaultsKey)
        XCTAssertEqual(MainTabOrder(defaults: defaults).tabs, [.settings, .chats, .news, .calls, .contacts])
    }

    func testSavedOrderWithNewsIsKeptAndUnknownKeysAreDropped() {
        defaults.set(["news", "bogus", "settings", "chats"], forKey: MainTabOrder.defaultsKey)
        XCTAssertEqual(MainTabOrder(defaults: defaults).tabs, [.news, .settings, .chats, .contacts, .calls])
    }

    func testInitialTabsHideNewsAndContactsSlot() {
        let order = MainTabOrder(defaults: defaults)
        XCTAssertEqual(order.initialTabs(showsNews: false, showsContactsSlot: false), [.calls, .chats, .settings])
        XCTAssertEqual(order.initialTabs(showsNews: true, showsContactsSlot: true), [.contacts, .calls, .chats, .news, .settings])
    }

    func testInsertionIndexCountsOnlyShownTabsBefore() {
        let order = MainTabOrder(defaults: defaults)
        let shown: Set<MainTab> = [.chats, .settings]
        XCTAssertEqual(order.insertionIndex(of: .contacts, isShown: shown.contains), 0)
        XCTAssertEqual(order.insertionIndex(of: .calls, isShown: shown.contains), 0)
        XCTAssertEqual(order.insertionIndex(of: .news, isShown: shown.contains), 1)
    }

    func testVisibleOrderSortsByTabIndex() {
        let indices: [MainTab: Int] = [.settings: 0, .chats: 1, .calls: 2]
        XCTAssertEqual(MainTabOrder.visibleOrder { indices[$0] }, [.settings, .chats, .calls])
    }

    func testSaveKeepsHiddenTabsAtTheirPreviousSlotAndPersists() {
        var order = MainTabOrder(defaults: defaults)
        order.save(visible: [.settings, .chats, .calls])
        XCTAssertEqual(order.tabs, [.contacts, .settings, .chats, .news, .calls])
        XCTAssertEqual(defaults.stringArray(forKey: MainTabOrder.defaultsKey), ["contacts", "settings", "chats", "news", "calls"])
        XCTAssertEqual(MainTabOrder(defaults: defaults).tabs, order.tabs)
    }
}
