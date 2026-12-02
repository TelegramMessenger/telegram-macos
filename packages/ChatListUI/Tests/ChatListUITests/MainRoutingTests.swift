import XCTest
@testable import ChatListUI

final class MainRoutingTests: XCTestCase {
    private final class Page {}

    func testSettingsReturnSelectsTheSidebarWhenNavigationComesBackToTheChat() {
        let chat = Page(), sidebar = Page(), entry = Page()
        let route = MainSettingsReturn()
        route.arm(returnController: chat, sidebar: sidebar, entry: entry)
        let step = route.navigationChanged(isSettingsTab: true, current: chat, entryInStack: { _ in true })
        XCTAssertTrue(step.map { $0 === sidebar } ?? false)
        XCTAssertNil(route.returnController)
        XCTAssertNil(route.entryController)
    }

    func testSettingsReturnStaysArmedWhileTheEntryIsInTheStack() {
        let chat = Page(), sidebar = Page(), entry = Page(), deeper = Page()
        let route = MainSettingsReturn()
        route.arm(returnController: chat, sidebar: sidebar, entry: entry)
        XCTAssertTrue(route.navigationChanged(isSettingsTab: true, current: deeper, entryInStack: { $0 === entry }) == nil)
        XCTAssertTrue(route.returnController === chat)
        XCTAssertTrue(route.navigationChanged(isSettingsTab: true, current: deeper, entryInStack: { _ in false }) == nil)
        XCTAssertNil(route.returnController)
        XCTAssertNil(route.returnSidebar)
    }

    func testSettingsReturnIgnoresOtherTabsAndUnarmedState() {
        let chat = Page()
        let route = MainSettingsReturn()
        XCTAssertTrue(route.navigationChanged(isSettingsTab: true, current: chat, entryInStack: { _ in false }) == nil)
        route.arm(returnController: chat, sidebar: nil, entry: nil)
        XCTAssertTrue(route.navigationChanged(isSettingsTab: false, current: chat, entryInStack: { _ in false }) == nil)
        XCTAssertTrue(route.returnController === chat)
        let step = route.navigationChanged(isSettingsTab: true, current: chat, entryInStack: { _ in false })
        XCTAssertTrue(step != nil)
        XCTAssertNil(step!)
    }

    func testAIAssistantReturnGoesBackToTheHistoryChat() {
        var route = MainAIAssistantReturn<Int>()
        route.enter(isAssistantChat: false, historyChat: 42, isEmptyPane: false)
        guard case let .chat(location) = route.leave(isAssistantChat: true) else { return XCTFail() }
        XCTAssertEqual(location, 42)
        guard case .none = route.leave(isAssistantChat: true) else { return XCTFail() }
    }

    func testAIAssistantReturnClosesAnEmptyPaneAndForgetsWhenTheUserMovedOn() {
        var route = MainAIAssistantReturn<Int>()
        route.enter(isAssistantChat: false, historyChat: nil, isEmptyPane: true)
        guard case .close = route.leave(isAssistantChat: true) else { return XCTFail() }
        route.enter(isAssistantChat: false, historyChat: 7, isEmptyPane: false)
        guard case .none = route.leave(isAssistantChat: false) else { return XCTFail() }
        guard case .none = route.leave(isAssistantChat: true) else { return XCTFail() }
    }

    func testAIAssistantReturnKeepsTheTargetWhenEnteringFromAnAssistantChat() {
        var route = MainAIAssistantReturn<Int>()
        route.enter(isAssistantChat: false, historyChat: 1, isEmptyPane: false)
        route.enter(isAssistantChat: true, historyChat: nil, isEmptyPane: false)
        guard case let .chat(location) = route.leave(isAssistantChat: true) else { return XCTFail() }
        XCTAssertEqual(location, 1)
        route.enter(isAssistantChat: false, historyChat: nil, isEmptyPane: false)
        guard case .none = route.leave(isAssistantChat: true) else { return XCTFail() }
    }
}
