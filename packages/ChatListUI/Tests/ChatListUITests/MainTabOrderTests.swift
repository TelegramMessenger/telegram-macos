import LoomUI
import XCTest
@testable import ChatListUI

final class MainTabOrderTests: XCTestCase {
    private var defaults: UserDefaults!, suite: String!
    override func setUp() { super.setUp(); suite = "MainTabOrderTests.\(UUID().uuidString)"; defaults = UserDefaults(suiteName: suite) }
    override func tearDown() { defaults.removePersistentDomain(forName: suite); super.tearDown() }

    func testDeferredSelectionKeepsTheCurrentTabUntilConfirmed() throws {
        TestTheme.scaledOnce
        let tabs = MainTabContainerHost(context: nil)
        tabs.add(tab: TabAnimatedItem(.symbol("settings"), controller: LoomScreenHost()))
        tabs.add(tab: TabAnimatedItem(.symbol("chats"), controller: LoomScreenHost()))
        tabs.select(index: 0)
        var confirm: (() -> Void)?
        tabs.requestSelection = { _, select in confirm = select }
        tabs.selectTab(at: 1)
        XCTAssertTrue(tabs.selectedTabIndex == 0 && tabs.current === tabs.tab(at: 0).controller)
        try XCTUnwrap(confirm)()
        XCTAssertTrue(tabs.selectedTabIndex == 1 && tabs.current === tabs.tab(at: 1).controller)
    }

    func testDefaultsMigrationInsertionAndPersistence() {
        var order = MainTabOrder(defaults: defaults)
        XCTAssertEqual(order.tabs, [.contacts, .calls, .news, .chats, .settings])
        XCTAssertEqual(order.initialTabs(showsNews: false, showsContactsSlot: false), [.calls, .chats, .settings])
        XCTAssertEqual(order.initialTabs(showsNews: true, showsContactsSlot: true), [.contacts, .calls, .news, .chats, .settings])
        let shown: Set<MainTab> = [.chats, .settings]
        for tab: MainTab in [.contacts, .calls, .news] { XCTAssertEqual(order.insertionIndex(of: tab, isShown: shown.contains), 0) }
        let indices: [MainTab: Int] = [.settings: 0, .chats: 1, .calls: 2]
        XCTAssertEqual(MainTabOrder.visibleOrder { indices[$0] }, [.settings, .chats, .calls])

        order.save(visible: [.settings, .chats, .calls])
        XCTAssertEqual(order.tabs, [.contacts, .settings, .news, .chats, .calls])
        XCTAssertEqual(defaults.stringArray(forKey: MainTabOrder.defaultsKey), ["contacts", "settings", "news", "chats", "calls"])
        XCTAssertEqual(MainTabOrder(defaults: defaults).tabs, order.tabs)

        defaults.set(["settings", "chats", "calls", "contacts"], forKey: MainTabOrder.defaultsKey)
        XCTAssertEqual(MainTabOrder(defaults: defaults).tabs, [.settings, .news, .chats, .calls, .contacts])
        defaults.set(["news", "bogus", "settings", "chats"], forKey: MainTabOrder.defaultsKey)
        XCTAssertEqual(MainTabOrder(defaults: defaults).tabs, [.news, .settings, .chats, .contacts, .calls])
    }
}
