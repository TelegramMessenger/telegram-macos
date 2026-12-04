import XCTest
import TGUIKit
@testable import ChatListUI

final class MainRoutingMoveTests: XCTestCase {
    private let legacyBehaviors = [
        "1a. Minimisize stops search before any routing action.",
        "1b. Single layout reads the stack before closing root navigation and only animates when requested and the stack count is one. Other layouts leave navigation open.",
        "1c. Settings selects the chats index, then search rereads and focuses the current tab.",
        "1d. Other tabs receive the animation and text unchanged in dual layout. An absent tab does nothing.",
        "2. Downloads only routes from the chats tab, to the top chat list or its tab bar's current chat list. An unrelated or absent controller does nothing.",
        "3. Open chat uses the same branches and forwards the index and force flag.",
        "4a. Preferences requests full size when minimisized and stops if it stays minimisized.",
        "4b. Preferences closes the main controller's own navigation when the reread layout is single.",
        "4c. Preferences then selects the settings index, including after expanding to dual layout.",
        "5a. Calls stops when the calls tab is absent. Otherwise it requests dual layout.",
        "5b. Calls rereads the layout, stops if minimisized, and closes its own navigation if single.",
        "5c. Calls then selects the index obtained before the layout switch.",
    ]

    func testEveryLegacyBehaviorIsListed() {
        XCTAssertEqual(legacyBehaviors.count, 12)
    }

    private enum Tab {
        case chats, settings, other
    }

    private enum Event: Equatable {
        case layout(SplitViewState)
        case rootStackCount(Int)
        case closeRoot, closeOwnNavigation, needFullsize
        case switchSplitLayout(SplitViewState)
        case currentTab, isSettings, isChatsTabCurrent, chatsTop
        case chatIndex, settingsIndex, callsIndex
        case selectTab(Int)
        case focusSearch(Tab, Bool, String?)
        case makeDownloadSearch
        case openChat(Int, Bool)
    }

    private final class SearchTab: ViewController {
        let tab: Tab
        private let record: (Event) -> Void

        init(_ tab: Tab, record: @escaping (Event) -> Void) {
            self.tab = tab
            self.record = record
            super.init()
        }

        override func focusSearch(animated: Bool, text: String?) {
            record(.focusSearch(tab, animated, text))
        }
    }

    private final class ChatList: ViewController, MainChatListRouting {
        private let record: (Event) -> Void

        init(record: @escaping (Event) -> Void) {
            self.record = record
            super.init()
        }

        func makeDownloadSearch() {
            record(.makeDownloadSearch)
        }

        func openChat(_ index: Int, force: Bool) {
            record(.openChat(index, force))
        }
    }

    private final class Route {
        var layout: SplitViewState = .dual
        var stackCount = 1
        var layoutAfterFullsize: SplitViewState?
        var layoutAfterSwitch: SplitViewState?
        var currentTab: ViewController?
        var isChatsTabCurrent = true
        var chatsTop: ViewController?
        var callsIndex: Int? = 6
        var events: [Event] = []
        private var tabBarChild: ViewController?

        lazy var chatList = ChatList { [weak self] in self?.events.append($0) }

        func searchTab(_ tab: Tab) -> SearchTab {
            return SearchTab(tab) { [weak self] in self?.events.append($0) }
        }

        func embedInTabBar(_ current: ViewController) {
            tabBarChild = current
            let tabBar = MainTabContainerHost()
            tabBar.current = current
            chatsTop = tabBar
        }

        var target: MainRoutingTarget {
            return MainRoutingTarget(
                layout: { [weak self] in
                    guard let self else { return .minimisize }
                    events.append(.layout(layout))
                    return layout
                },
                rootStackCount: { [weak self] in
                    guard let self else { return 0 }
                    events.append(.rootStackCount(stackCount))
                    return stackCount
                },
                closeRoot: { [weak self] in
                    self?.events.append(.closeRoot)
                    self?.stackCount = 1
                },
                closeOwnNavigation: { [weak self] in self?.events.append(.closeOwnNavigation) },
                needFullsize: { [weak self] in
                    guard let self else { return }
                    events.append(.needFullsize)
                    layout = layoutAfterFullsize ?? layout
                },
                switchSplitLayout: { [weak self] in
                    guard let self else { return }
                    events.append(.switchSplitLayout($0))
                    layout = layoutAfterSwitch ?? layout
                },
                currentTab: { [weak self] in
                    self?.events.append(.currentTab)
                    return self?.currentTab
                },
                isChatsTabCurrent: { [weak self] in
                    self?.events.append(.isChatsTabCurrent)
                    return self?.isChatsTabCurrent ?? false
                },
                chatsTop: { [weak self] in
                    self?.events.append(.chatsTop)
                    return self?.chatsTop
                },
                isSettings: { [weak self] in
                    self?.events.append(.isSettings)
                    return ($0 as? SearchTab)?.tab == .settings
                },
                selectTab: { [weak self] in
                    guard let self else { return }
                    events.append(.selectTab($0))
                    if $0 == 2 {
                        currentTab = searchTab(.chats)
                    }
                },
                chatIndex: { [weak self] in
                    self?.events.append(.chatIndex)
                    return 2
                },
                settingsIndex: { [weak self] in
                    self?.events.append(.settingsIndex)
                    return 4
                },
                callsIndex: { [weak self] in
                    self?.events.append(.callsIndex)
                    return self?.callsIndex
                }
            )
        }
    }

    func testFocusSearchStopsWhenMinimisized() {
        let route = Route()
        route.layout = .minimisize
        route.currentTab = route.searchTab(.settings)
        MainRouting.focusSearch(animated: true, text: "query", in: route.target)
        XCTAssertEqual(route.events, [.layout(.minimisize)])
    }

    func testFocusSearchInSingleLayoutReadsTheStackBeforeClosingRoot() {
        for stackCount in [1, 2] {
            let route = Route()
            route.layout = .single
            route.stackCount = stackCount
            route.currentTab = route.searchTab(.chats)
            MainRouting.focusSearch(animated: true, text: "query", in: route.target)
            XCTAssertEqual(route.events, [
                .layout(.single), .layout(.single), .rootStackCount(stackCount), .layout(.single), .closeRoot,
                .currentTab, .isSettings, .currentTab, .focusSearch(.chats, stackCount == 1, "query"),
            ])
        }
    }

    func testFocusSearchInSingleLayoutStillClosesRootWhenAnimationIsOff() {
        let route = Route()
        route.layout = .single
        route.currentTab = route.searchTab(.chats)
        MainRouting.focusSearch(animated: false, text: nil, in: route.target)
        XCTAssertEqual(route.events, [
            .layout(.single), .layout(.single), .closeRoot,
            .currentTab, .isSettings, .currentTab, .focusSearch(.chats, false, nil),
        ])
    }

    func testFocusSearchFromSettingsSelectsAndFocusesTheNewTab() {
        let route = Route()
        route.currentTab = route.searchTab(.settings)
        MainRouting.focusSearch(animated: true, text: "query", in: route.target)
        XCTAssertEqual(route.events, [
            .layout(.dual), .layout(.dual), .layout(.dual), .currentTab, .isSettings,
            .chatIndex, .selectTab(2), .currentTab, .focusSearch(.chats, true, "query"),
        ])
    }

    func testFocusSearchKeepsTheOtherTabSelected() {
        let route = Route()
        route.currentTab = route.searchTab(.other)
        MainRouting.focusSearch(animated: false, text: "query", in: route.target)
        XCTAssertEqual(route.events, [
            .layout(.dual), .layout(.dual), .currentTab, .isSettings, .currentTab, .focusSearch(.other, false, "query"),
        ])
    }

    func testFocusSearchWithNoCurrentTabStops() {
        let route = Route()
        MainRouting.focusSearch(animated: true, text: "query", in: route.target)
        XCTAssertEqual(route.events, [.layout(.dual), .layout(.dual), .layout(.dual), .currentTab])
    }

    func testDownloadSearchFromAnotherTabDoesNothing() {
        let route = Route()
        route.isChatsTabCurrent = false
        route.chatsTop = route.chatList
        MainRouting.makeDownloadSearch(in: route.target)
        XCTAssertEqual(route.events, [.isChatsTabCurrent])
    }

    func testDownloadSearchUsesTheTopChatList() {
        let route = Route()
        route.chatsTop = route.chatList
        MainRouting.makeDownloadSearch(in: route.target)
        XCTAssertEqual(route.events, [.isChatsTabCurrent, .chatsTop, .makeDownloadSearch])
    }

    func testDownloadSearchUsesTheTabBarsCurrentChatList() {
        let route = Route()
        route.embedInTabBar(route.chatList)
        MainRouting.makeDownloadSearch(in: route.target)
        XCTAssertEqual(route.events, [.isChatsTabCurrent, .chatsTop, .makeDownloadSearch])
    }

    func testDownloadSearchIgnoresAnUnrelatedTabBarChild() {
        let route = Route()
        route.embedInTabBar(ViewController())
        MainRouting.makeDownloadSearch(in: route.target)
        XCTAssertEqual(route.events, [.isChatsTabCurrent, .chatsTop])
    }

    func testOpenChatFromAnotherTabDoesNothing() {
        let route = Route()
        route.isChatsTabCurrent = false
        route.chatsTop = route.chatList
        MainRouting.openChat(7, force: true, in: route.target)
        XCTAssertEqual(route.events, [.isChatsTabCurrent])
    }

    func testOpenChatForwardsIndexAndForceToTheTopChatList() {
        let route = Route()
        route.chatsTop = route.chatList
        MainRouting.openChat(7, force: true, in: route.target)
        XCTAssertEqual(route.events, [.isChatsTabCurrent, .chatsTop, .openChat(7, true)])
    }

    func testOpenChatForwardsIndexAndForceToTheTabBarsCurrentChatList() {
        let route = Route()
        route.embedInTabBar(route.chatList)
        MainRouting.openChat(3, force: false, in: route.target)
        XCTAssertEqual(route.events, [.isChatsTabCurrent, .chatsTop, .openChat(3, false)])
    }

    func testOpenChatIgnoresAnUnrelatedTabBarChild() {
        let route = Route()
        route.embedInTabBar(ViewController())
        MainRouting.openChat(7, force: true, in: route.target)
        XCTAssertEqual(route.events, [.isChatsTabCurrent, .chatsTop])
    }

    func testChatListActionsIgnoreAnUnrelatedOrAbsentTopController() {
        for top in [ViewController(), nil] {
            let route = Route()
            route.chatsTop = top
            MainRouting.makeDownloadSearch(in: route.target)
            XCTAssertEqual(route.events, [.isChatsTabCurrent, .chatsTop])
            route.events.removeAll()
            MainRouting.openChat(7, force: true, in: route.target)
            XCTAssertEqual(route.events, [.isChatsTabCurrent, .chatsTop])
        }
    }

    func testPreferencesStopsWhenFullsizeLeavesTheLayoutMinimisized() {
        let route = Route()
        route.layout = .minimisize
        MainRouting.showPreferences(in: route.target)
        XCTAssertEqual(route.events, [.layout(.minimisize), .needFullsize, .layout(.minimisize)])
    }

    func testPreferencesSelectsSettingsAfterFullsizeChangesTheLayoutToDual() {
        let route = Route()
        route.layout = .minimisize
        route.layoutAfterFullsize = .dual
        MainRouting.showPreferences(in: route.target)
        XCTAssertEqual(route.events, [
            .layout(.minimisize), .needFullsize, .layout(.dual), .layout(.dual), .settingsIndex, .selectTab(4),
        ])
    }

    func testPreferencesClosesOwnNavigationBeforeSelectingSettingsInSingleLayout() {
        let route = Route()
        route.layout = .single
        MainRouting.showPreferences(in: route.target)
        XCTAssertEqual(route.events, [
            .layout(.single), .layout(.single), .layout(.single), .closeOwnNavigation, .settingsIndex, .selectTab(4),
        ])
    }

    func testPreferencesOnlySelectsSettingsInDualLayout() {
        let route = Route()
        MainRouting.showPreferences(in: route.target)
        XCTAssertEqual(route.events, [.layout(.dual), .layout(.dual), .layout(.dual), .settingsIndex, .selectTab(4)])
    }

    func testCallsDoesNothingWhenTheTabIsAbsent() {
        let route = Route()
        route.callsIndex = nil
        MainRouting.showCalls(in: route.target)
        XCTAssertEqual(route.events, [.callsIndex])
    }

    func testCallsRequestsDualAndStopsWhenTheLayoutStaysMinimisized() {
        let route = Route()
        route.layout = .minimisize
        MainRouting.showCalls(in: route.target)
        XCTAssertEqual(route.events, [.callsIndex, .switchSplitLayout(.dual), .layout(.minimisize)])
    }

    func testCallsClosesOwnNavigationBeforeSelectingCallsIfTheResultingLayoutIsSingle() {
        let route = Route()
        route.layoutAfterSwitch = .single
        MainRouting.showCalls(in: route.target)
        XCTAssertEqual(route.events, [
            .callsIndex, .switchSplitLayout(.dual), .layout(.single), .layout(.single), .closeOwnNavigation, .selectTab(6),
        ])
    }

    func testCallsSelectsCallsIfTheResultingLayoutIsDual() {
        let route = Route()
        route.layout = .minimisize
        route.layoutAfterSwitch = .dual
        MainRouting.showCalls(in: route.target)
        XCTAssertEqual(route.events, [.callsIndex, .switchSplitLayout(.dual), .layout(.dual), .layout(.dual), .selectTab(6)])
    }
}
