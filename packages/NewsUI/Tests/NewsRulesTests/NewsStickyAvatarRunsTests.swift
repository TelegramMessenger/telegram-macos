import Foundation
import NewsRules
import XCTest

final class NewsStickyAvatarRunsTests: XCTestCase {
    private final class Post {
        let id: Int
        let channel: Int?
        var height: CGFloat
        var offset: CGFloat = 0

        init(_ id: Int, _ channel: Int?, _ height: CGFloat = 200) {
            self.id = id
            self.channel = channel
            self.height = height
        }
    }

    private func feed(_ posts: [Post], revision: Int? = nil, read: @escaping () -> Void = {}) -> NewsStickyAvatarRuns<Int>.Feed {
        .init(count: posts.count, revision: revision, row: { ObjectIdentifier(posts[$0]) }, height: { posts[$0].height }, post: { index in
            read()
            let post = posts[index]
            return post.channel.map { .init(id: post.id, channel: $0, galleryTop: 40, galleryHeight: 100) { post.offset } }
        })
    }

    private func update(_ runs: inout NewsStickyAvatarRuns<Int>, _ posts: [Post], top: CGFloat, revision: Int? = nil) -> (changed: Set<Int>, rebuilt: Bool) {
        runs.update(feed(posts, revision: revision), viewportTop: top, viewportInset: 0, viewportHeight: 300)
    }

    func testPostsOfOneChannelShareAnAvatarAndOtherRowsSplitThem() {
        var runs = NewsStickyAvatarRuns<Int>()
        let posts = [Post(1, 7), Post(2, 7), Post(3, 8), Post(4, 8), Post(5, nil), Post(6, 8)]
        _ = update(&runs, posts, top: 0)
        XCTAssertEqual([1, 2, 3, 4, 5, 6].map { runs.placement.rows[$0]?.mode }, [.own, .hidden, .own, .hidden, nil, .own])
        XCTAssertTrue(runs.placement.pinned.isEmpty)
    }

    func testScrollingReportsOnlyTheRowsWhoseAvatarChanges() {
        var runs = NewsStickyAvatarRuns<Int>()
        let posts = [Post(1, 7), Post(2, 7), Post(3, 8)]
        XCTAssertEqual(update(&runs, posts, top: 0).changed, [2])
        let still = update(&runs, posts, top: 0)
        XCTAssertTrue(still.changed.isEmpty)
        XCTAssertFalse(still.rebuilt)
        XCTAssertEqual(update(&runs, posts, top: 50).changed, [1])
        XCTAssertEqual(runs.placement.pinned, [NewsStickyAvatars.Pinned(id: 1, owner: 1, x: 0, y: 12)])
        XCTAssertEqual(update(&runs, posts, top: 390).changed, [2])
        XCTAssertEqual(runs.placement.rows[2]?.mode, .end)
        XCTAssertEqual(update(&runs, posts, top: 0).changed, [1, 2])
    }

    func testRowsAreReadAgainOnlyForANewRevisionOrANewHeight() {
        var runs = NewsStickyAvatarRuns<Int>()
        let posts = [Post(1, 7), Post(2, 7)]
        var reads = 0
        func place(_ revision: Int?) -> Bool {
            runs.update(feed(posts, revision: revision) { reads += 1 }, viewportTop: 0, viewportInset: 0, viewportHeight: 300).rebuilt
        }
        XCTAssertTrue(place(1))
        XCTAssertFalse(place(1))
        XCTAssertEqual(reads, 2)
        XCTAssertTrue(place(2))
        XCTAssertTrue(place(nil))
        XCTAssertFalse(place(nil))
        posts[0].height = 240
        XCTAssertTrue(place(nil))
        XCTAssertEqual(reads, 8)
    }

    func testAScrolledGalleryMovesThePinnedAvatarWithoutReadingTheRowsAgain() {
        var runs = NewsStickyAvatarRuns<Int>()
        let posts = [Post(1, 7, 400)]
        _ = update(&runs, posts, top: 60, revision: 1)
        XCTAssertEqual(runs.placement.pinned.first?.x, 0)
        posts[0].offset = 25
        XCTAssertFalse(update(&runs, posts, top: 60, revision: 1).rebuilt)
        XCTAssertEqual(runs.placement.pinned.first?.x, -25)
    }

    func testAnyWayOfScrollingEndsLikeAFreshPlacement() {
        let posts = (0 ..< 200).map { Post($0, $0 % 11 == 0 ? nil : $0 / 3, CGFloat(120 + $0 * 37 % 300)) }
        var runs = NewsStickyAvatarRuns<Int>()
        var top: CGFloat = 0
        for step in 0 ..< 400 {
            top = step % 40 == 0 ? CGFloat(step * 7919 % 50_000) : max(0, top + CGFloat(step * 31 % 260 - 110))
            _ = update(&runs, posts, top: top, revision: 1)
            var fresh = NewsStickyAvatarRuns<Int>()
            _ = update(&fresh, posts, top: top, revision: 1)
            let near = Set(fresh.placement.pinned.map(\.id))
            XCTAssertEqual(runs.placement.pinned.filter { near.contains($0.id) }, fresh.placement.pinned, "\(top)")
            XCTAssertEqual(runs.placement.rows, fresh.placement.rows, "\(top)")
        }
    }

    func testSuspendingGivesEveryRowItsAvatarBack() {
        var runs = NewsStickyAvatarRuns<Int>()
        let posts = [Post(1, 7), Post(2, 7), Post(3, 8)]
        _ = update(&runs, posts, top: 50)
        XCTAssertEqual(runs.suspend(), [1, 2])
        XCTAssertTrue(runs.placement.rows.isEmpty)
        XCTAssertTrue(runs.placement.pinned.isEmpty)
    }
}
