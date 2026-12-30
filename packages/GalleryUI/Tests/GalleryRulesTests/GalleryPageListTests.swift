import XCTest
@testable import GalleryRules

final class GalleryPageListTests: XCTestCase {
    private final class Page {
        let id: String
        let pageId: AnyHashable
        init(_ id: String, pageId: AnyHashable? = nil) { (self.id, self.pageId) = (id, pageId ?? AnyHashable(id)) }
    }

    private struct Link {
        var pages: [Page] = []
        var selected: Int?
        private var shown: [AnyHashable] = []

        init(_ pictures: String...) { update(pictures) }

        var pictures: [String] { pages.map(\.id) }
        var picture: String? { selected.map { pages[$0].id } }

        mutating func update(_ pictures: [String]) {
            let ids = galleryPictureIDs(Array(pictures.dropFirst()))
            let new = pictures.prefix(1).map { Page($0) } + zip(pictures.dropFirst(), ids).map { Page($0, pageId: $1) }
            let changes = galleryPageChanges(from: shown, to: new, id: \.pageId)
            let open = selected.map { (id: pages[$0].pageId, index: $0) }
            shown = new.map(\.pageId)
            var removed: [Page] = []
            for index in changes.deleted.reversed() where pages.count > index { removed.append(pages.remove(at: index)) }
            GalleryPages.insertItems(changes.inserted, into: &pages, removed: removed, id: \.pageId, register: { _ in })
            selected = pages.isEmpty ? nil : galleryPageIndex(showing: open, in: shown) ?? 0
        }
    }

    private func opened(_ medias: [String], at index: Int) -> (pages: [String], selected: String?) {
        let opening = galleryOpening(at: index, of: medias) { $0.hasPrefix("audio") ? nil : Page($0) }
        var pages: [Page] = []
        GalleryPages.insertItems(opening.pages, into: &pages, removed: [], id: { $0.id }, register: { _ in })
        guard !pages.isEmpty else { return ([], nil) }
        return (pages.map(\.id), pages[min(max(0, opening.selected), pages.count - 1)].id)
    }

    private func pages(after updates: [[String]]) -> [String] {
        var link = Link()
        for pictures in updates { link.update(pictures) }
        return link.pictures
    }

    func testThePictureAfterAnAudioFileOpensItself() {
        let article = ["photo1", "audio", "photo2", "photo3"]
        XCTAssertEqual(opened(article, at: 2).selected, "photo2")
        XCTAssertEqual(opened(article, at: 3).selected, "photo3")
        XCTAssertEqual(opened(article, at: 2).pages, ["photo1", "photo2", "photo3"])
    }

    func testEveryPictureOfAnArticleOpensItself() {
        let article = ["audio1", "photo1", "video1", "audio2", "audio3", "photo2", "photo3", "audio4"]
        for (index, media) in article.enumerated() where !media.hasPrefix("audio") {
            XCTAssertEqual(opened(article, at: index).selected, media)
        }
    }

    func testAnArticleWithoutAudioOpensAsItIs() {
        let article = ["photo1", "video1", "photo2"]
        for (index, media) in article.enumerated() {
            XCTAssertEqual(opened(article, at: index).selected, media)
            XCTAssertEqual(opened(article, at: index).pages, article)
        }
    }

    func testAnIndexWithoutAPageOpensTheNearestOne() {
        let article = ["photo1", "audio1", "photo2", "audio2"]
        XCTAssertEqual(opened(article, at: 1).selected, "photo2")
        XCTAssertEqual(opened(article, at: 3).selected, "photo2")
        XCTAssertEqual(opened(article, at: 9).selected, "photo2")
        XCTAssertEqual(opened(article, at: -1).selected, "photo1")
        XCTAssertNil(opened(["audio1"], at: 0).selected)
    }

    func testAnUpdateDoesNotRepeatThePictureOfALink() {
        XCTAssertEqual(pages(after: [["message"], ["message"], ["message"]]), ["message"])
    }

    func testAnUpdateDoesNotRepeatTheOtherPicturesOfALink() {
        let link = ["message", "1", "2"]
        XCTAssertEqual(pages(after: [link, link]), link)
    }

    func testAnUpdateKeepsThePagesThatAreOpen() {
        var link = Link("message", "2")
        let open = link.pages
        link.update(["message", "1", "2", "3"])
        XCTAssertEqual(link.pictures, ["message", "1", "2", "3"])
        XCTAssertTrue(link.pages[0] === open[0] && link.pages[2] === open[1])
    }

    func testPicturesThatLeftTheLinkAreRemoved() {
        XCTAssertEqual(pages(after: [["message", "1", "2", "3"], ["message", "2"]]), ["message", "2"])
        XCTAssertEqual(pages(after: [["message", "a", "b", "c"], ["message", "b", "c"]]), ["message", "b", "c"])
        XCTAssertEqual(pages(after: [["message", "a", "b", "c"], ["message", "b", "c"], ["message", "b", "c", "d"]]), ["message", "b", "c", "d"])
    }

    func testPicturesOfALinkFollowItsOrder() {
        XCTAssertEqual(pages(after: [["message", "a", "b", "c"], ["message", "c", "a", "b"], ["message", "a", "b"]]), ["message", "a", "b"])
        XCTAssertEqual(pages(after: [["message", "a", "b", "c"], ["message", "c", "d", "a"]]), ["message", "c", "d", "a"])
    }

    func testAPictureUsedTwiceInALinkHasTwoPages() {
        var link = Link("message", "a", "b", "a")
        XCTAssertEqual(link.pictures, ["message", "a", "b", "a"])
        XCTAssertFalse(link.pages[1] === link.pages[3])
        link.selected = 3
        link.update(["message", "a", "b", "a"])
        XCTAssertEqual(link.selected, 3)
    }

    func testEveryPictureOfALinkHasItsOwnName() {
        XCTAssertEqual(galleryPictureIDs(["a", "a"]).map { "\($0)" }, ["a_0", "a_1"])
    }

    func testAnUpdateKeepsThePictureOnTheScreen() {
        var link = Link("message", "a", "b", "c")
        XCTAssertEqual(link.selected, 0)
        link.selected = 2
        link.update(["message", "a", "b", "c"])
        XCTAssertEqual(link.picture, "b")
        link.update(["message", "b", "c"])
        XCTAssertEqual(link.picture, "b")
        link.update(["message", "d", "c", "b"])
        XCTAssertEqual(link.picture, "b")
    }

    func testTheNextPictureOpensWhenTheOneOnTheScreenIsRemoved() {
        var link = Link("message", "a", "b", "c")
        link.selected = 2
        link.update(["message", "a", "c"])
        XCTAssertEqual(link.picture, "c")
        link.update(["message", "a"])
        XCTAssertEqual(link.picture, "a")
        link.update([])
        XCTAssertNil(link.picture)
    }

    func testADeletedMessageLeavesNoPages() {
        XCTAssertEqual(pages(after: [["message"], []]), [])
        XCTAssertEqual(pages(after: [["message", "1", "2"], []]), [])
        XCTAssertEqual(pages(after: [["message"], ["message"], []]), [])
        XCTAssertEqual(pages(after: [[]]), [])
    }
}
