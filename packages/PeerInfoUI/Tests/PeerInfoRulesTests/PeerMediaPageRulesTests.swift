import XCTest
@testable import PeerInfoRules

final class PeerMediaPageRulesTests: XCTestCase {
    func testActionsNeedASelectionThatAllowsThem() {
        func actions(_ items: [Int], selected: Int, delete: Set<Int> = [1, 2], forward: Set<Int> = [1, 2]) -> [Bool] {
            let result = peerMediaBasicActions(items, selectedCount: selected, canDelete: delete.contains, canForward: forward.contains)
            return [result.delete, result.forward]
        }
        XCTAssertEqual(actions([], selected: 0), [false, false])
        XCTAssertEqual(actions([], selected: 1), [true, true])
        XCTAssertEqual(actions([1, 2], selected: 2), [true, true])
        XCTAssertEqual(actions([1, 2], selected: 2, forward: [1]), [true, false])
        XCTAssertEqual(actions([1, 2], selected: 2, delete: [2]), [false, true])
    }

    func testOnlyTheTopOfTheMediaLetsTheProfileHide() {
        func canHide(_ mode: Tab?, searching: Bool = false, selecting: Bool = false, atTop: Bool) -> Bool {
            peerMediaProfileCanHide(searching: searching, selecting: selecting, mode: mode, mediaIsAtTop: atTop)
        }
        XCTAssertTrue(canHide(.photoOrVideo, atTop: true))
        XCTAssertFalse(canHide(.photoOrVideo, atTop: false))
        XCTAssertTrue(canHide(.file, atTop: false))
        XCTAssertTrue(canHide(nil, atTop: false))
        XCTAssertFalse(canHide(.file, searching: true, atTop: true))
        XCTAssertFalse(canHide(.file, selecting: true, atTop: true))
    }

    func testABigGroupCountsOnlyRecentMembers() {
        XCTAssertEqual([nil, 200, 201].map(peerMediaProfileUsesRecentOnlineCount), [false, false, true])
    }

    func testTheRequestedTabOpensOnceTheScreenShowsTheSameTabs() throws {
        let navigation = try ProfileDocument.navigation()
        var request = PeerMediaTabRequest(opening: PeerMediaPendingTab(mode: Tab.gifts, until: 3))
        func next(_ tabs: [Tab], loaded: Bool = true, declared: [String]? = nil) -> Tab? {
            request.next(navigation, loaded: loaded, available: tabs, declared: declared ?? tabs.map { "\($0.rawValue)" })
        }
        XCTAssertNil(next([.gifts, .file]))
        request.replace(with: .file)
        XCTAssertNil(request.opening)
        XCTAssertNil(next([.file], loaded: false))
        XCTAssertNil(next([.gifts, .file], declared: ["-5"]))
        XCTAssertEqual(request.tab, .file)
        XCTAssertEqual(next([.gifts, .saved]), .saved)
        XCTAssertEqual(request.tab, .file)
        XCTAssertNil(next([.gifts, .saved]))
        XCTAssertEqual(next([.gifts, .file]), .file)
        XCTAssertNil(request.tab)
        XCTAssertNil(next([.gifts, .file]))
        request.replace(with: .file)
        XCTAssertEqual(next([.gifts, .saved]), .saved)
        request.replace(with: .file)
        XCTAssertEqual(next([.gifts, .saved]), .saved)
        request.clear()
        XCTAssertNil(request.tab)
    }
}
