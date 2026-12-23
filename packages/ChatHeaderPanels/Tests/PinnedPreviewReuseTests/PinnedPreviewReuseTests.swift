import XCTest
import PinnedPreviewReuse

final class PinnedPreviewReuseTests: XCTestCase {
    private final class Item {}

    func testUnchangedMessageKeepsItsThumbnail() {
        var source = PinnedPreviewSource<Item>()
        let message = Item()
        XCTAssertTrue(source.replace(with: message, scale: 2))
        XCTAssertFalse(source.replace(with: message, scale: 2))
    }

    func testAnotherMessageOrScaleReloadsTheThumbnail() {
        var source = PinnedPreviewSource<Item>()
        let first = Item(), second = Item()
        XCTAssertTrue(source.replace(with: first, scale: 1))
        XCTAssertTrue(source.replace(with: first, scale: 2))
        XCTAssertTrue(source.replace(with: second, scale: 2))
        XCTAssertTrue(source.replace(with: first, scale: 2))
    }

    func testPreviewDoesNotRetainItsMessage() {
        var source = PinnedPreviewSource<Item>()
        weak var released: Item?
        do {
            let message = Item()
            released = message
            XCTAssertTrue(source.replace(with: message, scale: 2))
        }
        XCTAssertNil(released)
        XCTAssertTrue(source.replace(with: Item(), scale: 2))
    }

    func testReusedPartsStayAndDroppedPartsRetire() {
        var parts = PinnedPreviewParts<String, Item>()
        let kept = Item(), dropped = Item(), added = Item()
        XCTAssertTrue(parts.replace(with: ["kept": kept, "dropped": dropped]).isEmpty)
        let retired = parts.replace(with: ["kept": kept, "added": added])
        XCTAssertEqual(retired.count, 1)
        XCTAssertTrue(retired.first === dropped)
        XCTAssertEqual(Set(parts.current.keys), ["kept", "added"])
        XCTAssertTrue(parts.current["kept"] === kept)
    }

    func testRebuiltPartRetiresTheOneItReplaces() {
        var parts = PinnedPreviewParts<String, Item>()
        let small = Item(), large = Item()
        _ = parts.replace(with: ["emoji": small])
        let retired = parts.replace(with: ["emoji": large])
        XCTAssertEqual(retired.count, 1)
        XCTAssertTrue(retired.first === small)
        XCTAssertTrue(parts.current["emoji"] === large)
    }

    func testClearingThePreviewRetiresEveryPart() {
        var parts = PinnedPreviewParts<Int, Item>()
        _ = parts.replace(with: [0: Item(), 1: Item()])
        XCTAssertEqual(parts.replace(with: [:]).count, 2)
        XCTAssertTrue(parts.current.isEmpty)
        XCTAssertTrue(parts.replace(with: [:]).isEmpty)
    }
}
