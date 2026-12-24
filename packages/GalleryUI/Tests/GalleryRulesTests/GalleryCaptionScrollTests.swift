import XCTest
@testable import GalleryRules

final class GalleryCaptionScrollTests: XCTestCase {
    func testPanelSizeAddsTheInsetAndCapsTheInitialHeight() {
        XCTAssertEqual(GalleryCaptionScroll.panelSize(content: CGSize(width: 200, height: 300)), CGSize(width: 210, height: 130))
        XCTAssertEqual(GalleryCaptionScroll.panelSize(content: CGSize(width: 200, height: 50)), CGSize(width: 210, height: 60))
    }

    func testDocumentHeightAndContentRectFollowTheScrollOffset() {
        let content = CGSize(width: 200, height: 300)
        XCTAssertEqual(GalleryCaptionScroll.documentHeight(content: content), 310)
        XCTAssertEqual(GalleryCaptionScroll.contentRect(content: content, offset: 0), CGRect(x: 5, y: 5, width: 200, height: 300))
        XCTAssertEqual(GalleryCaptionScroll.contentRect(content: content, offset: 20), CGRect(x: 5, y: -15, width: 200, height: 300))
    }

    func testSecondToggleDuringAFoldStartsFromTheFoldTarget() {
        let start = CGRect(x: 100, y: 100, width: 210, height: 130)
        let first = GalleryCaptionFold.target(base: start, delta: 20)
        XCTAssertEqual(first, CGRect(x: 100, y: 120, width: 210, height: 150))

        let union = start.union(first)
        XCTAssertEqual(union, CGRect(x: 100, y: 100, width: 210, height: 170))
        let second = GalleryCaptionFold.target(base: first, delta: -20)
        XCTAssertEqual(second, start)
        XCTAssertNotEqual(GalleryCaptionFold.target(base: union, delta: -20), start)
    }

    func testFoldInsetsPlaceTheBoxInsideTheUnionFrame() {
        let start = CGRect(x: 0, y: 100, width: 210, height: 130)
        let end = GalleryCaptionFold.target(base: start, delta: -30)
        let union = start.union(end)
        let from = GalleryCaptionFold.insets(of: start, in: union)
        let to = GalleryCaptionFold.insets(of: end, in: union)
        XCTAssertEqual(from.top, 0)
        XCTAssertEqual(from.bottom, 30)
        XCTAssertEqual(to.top, 60)
        XCTAssertEqual(to.bottom, 0)
        XCTAssertEqual(union.height - to.top - to.bottom, end.height)
    }

    func testContentRectFollowsTheBoxTopWhileFolding() {
        let rect = GalleryCaptionScroll.contentRect(content: CGSize(width: 100, height: 40), offset: 0, top: 12)
        XCTAssertEqual(rect, CGRect(x: 5, y: 17, width: 100, height: 40))
    }

    func testStaleCaptionFadeCompletionDoesNotRemoveCaptionAfterTransition() {
        XCTAssertTrue(shouldRemoveGalleryCaptionAfterFade(completed: true, fadeGeneration: 2, currentGeneration: 2))
        XCTAssertFalse(shouldRemoveGalleryCaptionAfterFade(completed: true, fadeGeneration: 2, currentGeneration: 3))
        XCTAssertFalse(shouldRemoveGalleryCaptionAfterFade(completed: false, fadeGeneration: 2, currentGeneration: 2))
    }
}
