import GifPickerState
import XCTest

final class GifPickerStateTests: XCTestCase {
    func testSearchPagesReplaceOrMergeWithoutChangingSavedGIFs() {
        var picker = GifPickerFiles<String>()
        picker.bind("recent", ["saved": "saved-file"], true)
        picker.bind("search", ["a": "original", "b": "first-page"], true)
        picker.bind("search", ["a": "replacement", "c": "second-page"], false)
        XCTAssertEqual(picker.media("gif:a"), "replacement")
        XCTAssertEqual(picker.file("b"), "first-page")
        XCTAssertEqual(picker.file("c"), "second-page")
        XCTAssertNil(picker.media("notgif:c"))
        picker.bind("search", ["fresh": "new-query"], true)
        XCTAssertNil(picker.file("a"))
        XCTAssertNil(picker.file("b"))
        XCTAssertNil(picker.file("c"))
        XCTAssertEqual(picker.file("fresh"), "new-query")
        picker.dropFeed("search")
        XCTAssertNil(picker.file("fresh"))
        XCTAssertEqual(picker.file("saved"), "saved-file")
    }

    func testPrunedFeedsDoNotBreakAnOpenMenuOrDrag() {
        var picker = GifPickerFiles<String>()
        picker.bind("recent", ["saved": "saved-file"], true)
        picker.bind("trending", ["unused": "unpinned", "a": "menu-file", "b": "drag-file"], true)
        picker.pinMenu("a")
        picker.pinDrag("b", "drag-file", ended: false)
        picker.retainFeeds(["recent"])
        XCTAssertNil(picker.file("unused"))
        XCTAssertEqual(picker.file("saved"), "saved-file")
        XCTAssertEqual(picker.file("a"), "menu-file")
        XCTAssertEqual(picker.media("gif:b"), "drag-file")
        picker.pinMenu("not-cached")
        picker.pinDrag("b", "drag-file", ended: true)
        XCTAssertNil(picker.file("a"))
        XCTAssertNil(picker.file("b"))
    }

    func testReleaseDiscardsFeedsAndPinsAndAllowsRefill() {
        var picker = GifPickerFiles<String>()
        picker.bind("search", ["hit": "search-file", "untouched": "not-pinned"], true)
        picker.pinMenu("hit")
        picker.pinDrag("drag", "drag-file", ended: false)
        picker.release()
        XCTAssertNil(picker.file("hit"))
        XCTAssertNil(picker.file("drag"))
        XCTAssertNil(picker.file("untouched"))
        picker.bind("recent", ["new": "refilled"], true)
        XCTAssertEqual(picker.file("new"), "refilled")
    }
}
