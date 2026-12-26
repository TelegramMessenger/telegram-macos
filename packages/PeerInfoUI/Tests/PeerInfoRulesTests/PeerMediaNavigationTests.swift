import LoomCore
import XCTest
@testable import PeerInfoRules

final class PeerMediaNavigationTests: XCTestCase {
    func testAnOpeningTabWaitsForTheListAndThenForItsDeadline() throws {
        let navigation = try ProfileDocument.navigation()
        let opening = PeerMediaPendingTab(mode: Tab.file, until: 10)
        func kept(at time: Double, loaded: Bool, _ modes: [Tab]) -> PeerMediaPendingTab<Tab>? {
            navigation.observe(opening: opening, observedAt: time, loaded: loaded, modes: modes, requested: nil, initial: .file).opening
        }
        XCTAssertEqual(kept(at: 11, loaded: false, []), opening)
        XCTAssertEqual(kept(at: 10, loaded: true, [.photoOrVideo]), opening)
        XCTAssertNil(kept(at: 11, loaded: true, [.photoOrVideo]))
        XCTAssertNil(kept(at: 3, loaded: true, [.photoOrVideo, .file]))
        XCTAssertNil(navigation.observe(opening: nil, observedAt: 3, loaded: false, modes: [], requested: nil, initial: nil).opening)
    }

    func testTheReadyTabIsTheOpeningOneTheRequestedOneOrItsNeighbour() throws {
        let navigation = try ProfileDocument.navigation()
        func ready(_ modes: [Tab], requested: Tab?, initial: Tab?) -> Tab? {
            navigation.observe(opening: nil, observedAt: 0, loaded: true, modes: modes, requested: requested, initial: initial).ready
        }
        XCTAssertEqual(ready([.gifts, .photoOrVideo], requested: nil, initial: .file), .file)
        XCTAssertEqual(ready([.gifts, .photoOrVideo], requested: nil, initial: nil), .gifts)
        XCTAssertEqual(ready([.gifts, .photoOrVideo, .saved], requested: .file, initial: .similarBots), .saved)
        XCTAssertNil(ready([], requested: nil, initial: nil))
    }

    func testARequestStaysPendingUntilItsTabAppears() throws {
        let navigation = try ProfileDocument.navigation()
        func request(loaded: Bool, _ modes: [Tab]) -> [Tab?] {
            let result = navigation.request(.file, loaded: loaded, available: modes)
            return [result.selected, result.pending]
        }
        XCTAssertEqual(request(loaded: false, [.file]), [nil, .file])
        XCTAssertEqual(request(loaded: true, [.gifts, .photoOrVideo, .saved]), [.saved, .file])
        XCTAssertEqual(request(loaded: true, [.gifts, .file]), [.file, nil])
    }

    func testASecondClickAndANewPageMoveTheProfile() throws {
        let navigation = try ProfileDocument.navigation()
        func reselect(shown: Tab?, clicked: Bool, hasTable: Bool) -> [Bool]? {
            navigation.reselect(.file, shown: shown, clickedTab: clicked, hasTable: hasTable).map { [$0.animated, $0.updated] }
        }
        XCTAssertEqual(reselect(shown: .file, clicked: true, hasTable: true), [true, true])
        XCTAssertEqual(reselect(shown: .file, clicked: false, hasTable: false), [true, false])
        XCTAssertNil(reselect(shown: .file, clicked: true, hasTable: false))
        XCTAssertNil(reselect(shown: .gifts, clicked: true, hasTable: true))
        func change(from previous: Tab?, to next: Tab?, _ tabs: [Tab]) -> [Bool] {
            let result = navigation.changePage(from: previous, to: next, tabs: tabs)
            return [result.animated, result.updated]
        }
        XCTAssertEqual(change(from: .file, to: .gifts, [.file, .gifts]), [true, true])
        XCTAssertEqual(change(from: .file, to: .gifts, [.gifts]), [true, false])
        XCTAssertEqual(change(from: nil, to: .gifts, [.gifts]), [false, false])
    }

    func testEscapeClearsTheSelectionBeforeItReachesAStory() throws {
        let navigation = try ProfileDocument.navigation()
        XCTAssertEqual(navigation.escape(selecting: false, showingStoryPage: false, searching: true), .closeSearch)
        XCTAssertEqual(navigation.escape(selecting: true, showingStoryPage: true), .clearSelection)
        XCTAssertEqual(navigation.escape(selecting: false, showingStoryPage: true), .storyPage)
        XCTAssertEqual(navigation.escape(selecting: false, showingStoryPage: false), .pass)
    }

    func testWithoutAnAnswerNothingMoves() {
        let navigation = PeerMediaNavigation<Tab> { _, _ in .null }
        let opening = PeerMediaPendingTab(mode: Tab.file, until: 10)
        let observed = navigation.observe(opening: opening, observedAt: 0, loaded: true, modes: [.file], requested: .file, initial: .file)
        XCTAssertEqual(observed.opening, opening)
        XCTAssertNil(observed.ready)
        let request = navigation.request(.file, loaded: true, available: [.file])
        XCTAssertEqual([request.selected, request.pending], [nil, .file])
        XCTAssertNil(navigation.reselect(.file, shown: .file, clickedTab: true, hasTable: true))
        XCTAssertFalse(navigation.changePage(from: .file, to: .gifts, tabs: [.file, .gifts]).animated)
        XCTAssertEqual(navigation.escape(selecting: true, showingStoryPage: false), .pass)
    }
}
