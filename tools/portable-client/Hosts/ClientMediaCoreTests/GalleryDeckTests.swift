import Foundation
import XCTest
@testable import ClientMediaCore

final class GalleryDeckTests: XCTestCase {
    private final class Page {
        let id: Int
        init(_ id: Int) { self.id = id }
    }

    private final class Watch {
        weak var page: Page?
        init(_ page: Page) { self.page = page }
    }

    private var made: [Watch] = []

    private func deck(_ ids: [Int], at id: Int) throws -> GalleryDeck<Int, Page> {
        try XCTUnwrap(GalleryDeck(ids, current: id) { [unowned self] in
            let page = Page($0)
            made.append(Watch(page))
            return page
        })
    }

    private var alive: [Int] { made.compactMap { $0.page?.id }.sorted() }

    func testMovesThroughTheNeighborsAndStopsAtBothEnds() throws {
        let deck = try deck([1, 2, 3], at: 2)
        XCTAssertTrue(deck.hasPrevious && deck.hasNext)
        XCTAssertTrue(deck.move(1))
        XCTAssertEqual(deck.id, 3)
        XCTAssertFalse(deck.hasNext)
        XCTAssertFalse(deck.move(1))
        XCTAssertTrue(deck.move(-1))
        XCTAssertTrue(deck.move(-1))
        XCTAssertFalse(deck.move(-1))
        XCTAssertEqual(deck.id, 1)
        XCTAssertEqual(deck.pages[1]?.id, 1)
    }

    func testKeepsOnlyTheCurrentPageAndItsNeighbors() throws {
        let deck = try deck(Array(0 ..< 50), at: 0)
        XCTAssertEqual(alive, [0, 1])
        XCTAssertEqual(made.first?.page?.id, 0)
        for step in 1 ..< 50 {
            deck.move(1)
            XCTAssertLessThanOrEqual(deck.pages.count, 3)
            XCTAssertEqual(alive, Array(step - 1 ... min(49, step + 1)))
        }
        XCTAssertEqual(made.count, 50)
    }

    func testANewListKeepsTheCurrentPage() throws {
        let deck = try deck([5], at: 5), page = deck.pages[5]
        deck.replace([1, 2])
        XCTAssertEqual(deck.ids, [5])
        deck.replace([3, 4, 5, 6])
        XCTAssertTrue(deck.pages[5] === page)
        XCTAssertEqual(deck.index, 2)
        XCTAssertEqual(alive, [4, 5, 6])
        XCTAssertNil(GalleryDeck([1, 2], current: 9) { $0 })
    }

    func testDeletingTheCurrentPageMovesToItsNeighborOrCloses() throws {
        let deck = try deck([5], at: 5)
        deck.replace([3, 4, 5, 6])
        deck.replace([3, 4, 6])
        XCTAssertEqual(deck.id, 6)
        deck.replace([3, 4])
        XCTAssertEqual(deck.id, 4)
        XCTAssertEqual(alive, [3, 4])
        deck.replace([])
        XCTAssertNil(deck.id)
        XCTAssertEqual(alive, [])
    }

    func testClosingReleasesEveryPage() throws {
        let deck = try deck([1, 2, 3], at: 2)
        XCTAssertEqual(alive, [1, 2, 3])
        deck.close()
        XCTAssertEqual(alive, [])
        XCTAssertNil(deck.id)
        XCTAssertFalse(deck.move(1))
    }
}
