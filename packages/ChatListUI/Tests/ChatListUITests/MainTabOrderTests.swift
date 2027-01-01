import InputDataUI
import LoomCore
import LoomUI
import SharedCore
import XCTest
@testable import ChatListUI

final class MainTabOrderTests: XCTestCase {
    private var defaults: UserDefaults!, suite: String!
    override func setUp() { super.setUp(); suite = "MainTabOrderTests.\(UUID().uuidString)"; defaults = UserDefaults(suiteName: suite) }
    override func tearDown() { defaults.removePersistentDomain(forName: suite); super.tearDown() }

    func testUnreadyTabWaitsAndFastClickShowsTheLastTab() throws {
        TestTheme.scaledOnce
        ControllerSignals.install()
        let env = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        let doc = Document(state: [StateSlot(name: "data", initial: .bool(false))],
                           nodes: [Node(kind: .text, props: [Prop(.text, .constant(.string("Ready")))])],
                           meta: ["ready": .string("data"), "readyWithoutTimeout": .bool(true)])
        let make = { try LoomScreenController(.binary(doc.encoded()), environment: env) }
        let first = LoomScreenHost(), second = try make(), third = try make(), tabs = MainTabContainerHost(context: nil)
        for (name, page) in [("chats", first), ("settings", second), ("calls", third)] {
            tabs.add(tab: TabAnimatedItem(.symbol(name), controller: page))
        }
        tabs.controller.loadViewIfNeeded(CGRect(x: 0, y: 0, width: 300, height: 400))
        let shown = { (tabs.controller as? LoomScreenController)?.currentState["pages"]?.asList?.compactMap(\.asString) ?? [] }
        let finish: (LoomScreenController) -> Void = { $0.set("data", .bool(true)); $0.platformView?.updateNow() }
        let key: (LoomScreenHost) -> String = MainTabBarModel.key
        tabs.select(index: 0)
        XCTAssertEqual(shown(), [key(first)])
        tabs.select(index: 1)
        XCTAssertTrue(tabs.current === second && shown() == [key(first)])
        tabs.select(index: 2)
        finish(second)
        XCTAssertTrue(tabs.current === third && shown() == [key(first)])
        finish(third)
        XCTAssertEqual(shown(), [key(third)])
        tabs.select(index: 0)
        XCTAssertEqual(shown(), [key(first)])
        tabs.select(index: 1)
        XCTAssertEqual(shown(), [key(second)])
    }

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
