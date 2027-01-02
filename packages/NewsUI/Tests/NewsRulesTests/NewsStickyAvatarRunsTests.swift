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

    func testBridgeRebuildsScrollsGalleryAndSuspends() {
        var runs = NewsStickyAvatarRuns<Int>()
        let posts = [Post(1, 7, 400), Post(2, 7)]
        _ = update(&runs, posts, top: 60, revision: 1)
        XCTAssertEqual(runs.placement.pinned, [NewsStickyAvatars.Pinned(id: 1, owner: 1, x: 0, y: 12)])
        posts[0].offset = 25
        XCTAssertFalse(update(&runs, posts, top: 60, revision: 1).rebuilt)
        XCTAssertEqual(runs.placement.pinned.first?.x, -25)
        XCTAssertEqual(runs.suspend(), [1, 2])
        XCTAssertTrue(runs.placement.rows.isEmpty)
        XCTAssertTrue(runs.placement.pinned.isEmpty)
    }
}
