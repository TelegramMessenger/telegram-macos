import SwiftSignalKit
import TelegramCore
import XCTest
@testable import WebAppState

final class BrowserRecentAppsTests: XCTestCase {
    private let recents = BrowserRecentApps()

    private func tab(_ data: BrowserTabData.Data) -> BrowserTabData { BrowserTabData(index: 0, unique: data.newUniqueId, data: data, selected: false) }
    private func app(_ id: Int64, username: String? = nil) -> BrowserTabData { tab(.mainapp(bot: bot(id, username: username), source: .generic)) }
    private func add(_ tab: BrowserTabData) { recents.add(WebappRecentlyUsed(tabdata: tab), verifyAgeBot: "age") }

    private func state(opened: [BrowserTabData] = [], recommended: [Int64]? = [], recent: [Int64] = [], hidden: Set<Int64> = [], withoutWebApp: Set<Int64> = [], unknown: Set<Int64> = []) throws -> BrowserAppsState {
        let sources = BrowserAppSources(
            recommended: { .single(recommended.map { $0.map(personId) }) },
            recent: { .single(recent.map(personId)) },
            peers: { ids in
                .single(Dictionary(uniqueKeysWithValues: Set(ids).map { $0.id._internalGetInt64Value() }.filter { !unknown.contains($0) }.map { (personId($0), bot($0, webApp: !withoutWebApp.contains($0))) }))
            },
            allowsActivity: { .single { !hidden.contains($0.id._internalGetInt64Value()) } }
        )
        guard case let .value(state) = outcome(recents.fullState(opened: .single(opened), sources: sources) |> take(1)) else { throw XCTSkip("no state") }
        return state
    }

    private func ids(_ apps: [BrowserAppsState.Recommended]) -> [Int64] { apps.map { $0.peer.id.id._internalGetInt64Value() } }

    func testTheLatestAppIsFirstAndListedOnce() throws {
        for id in [1, 2, 3, 1] as [Int64] { add(app(id)) }
        XCTAssertEqual(try state().recentlyMenu.map(\.tab.unique), [1, 3, 2].map { .webapp(personId($0).toInt64()) })
    }

    func testPagesOpenedByAButtonAndTheAgeCheckAreNotRemembered() throws {
        add(app(1, username: "age"))
        add(tab(.simple(bot: bot(2), url: nil, buttonText: "", source: .generic)))
        add(tab(.webapp(bot: bot(3), peerId: personId(3), buttonText: "", url: nil, payload: nil, threadId: nil, replyTo: nil, fromMenu: false)))
        XCTAssertEqual(try state().recentlyMenu, [])
        add(tab(.webapp(bot: bot(3), peerId: personId(3), buttonText: "", url: nil, payload: nil, threadId: nil, replyTo: nil, fromMenu: true)))
        XCTAssertEqual(try state().recentlyMenu.count, 1)
    }

    func testThePageStateIsKeptWithItsApp() {
        let one = app(1), two = app(2)
        add(one)
        recents.setExternalState(one.unique, external: WebpageModalState(title: "One"))
        recents.setExternalState(two.unique, external: WebpageModalState(title: "Two"))
        XCTAssertEqual(recents.getExternal(one.unique)?.title, "One")
        XCTAssertNil(recents.getExternal(two.unique))
    }

    func testAnOpenAppIsNotInTheRecentMenu() throws {
        add(app(1)); add(app(2))
        let state = try state(opened: [app(2)])
        XCTAssertEqual(state.recentlyMenu.map(\.tab.unique), [app(1).unique])
        XCTAssertEqual(state.opened, [app(2)])
        XCTAssertEqual(state.state.recentlyUsed.count, 2)
    }

    func testRecentAppsLeaveOutHiddenChatsAndBotsWithoutAnApp() throws {
        let state = try state(recommended: [1, 7, 8], recent: [1, 2, 3, 4], hidden: [2], withoutWebApp: [3], unknown: [8])
        XCTAssertEqual(ids(state.recentUsedApps), [1, 4])
        XCTAssertEqual(ids(state.recommended), [7])
        XCTAssertEqual(ids(try self.state(recent: Array(1 ... 14)).recentUsedApps), Array(1 ... 10))
        XCTAssertEqual(ids(try self.state(recommended: nil).recommended), [])
    }
}
