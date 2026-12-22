import XCTest
import InputDataUI
import LoomCore
@testable import GalleryUI

final class GalleryLoomScreensTests: XCTestCase {
    func testThumbnailReuseRequiresTheSameObjectsInTheSameOrder() {
        let first = NSMutableString(string: "first")
        let second = NSMutableString(string: "second")
        let replacement = NSMutableString(string: "first")
        let current = [first, second]
        XCTAssertEqual(first, replacement)
        XCTAssertTrue(GalleryThumbnails.canReuseThumbnails(current, for: [first, second]))
        XCTAssertFalse(GalleryThumbnails.canReuseThumbnails(current, for: [replacement, second]))
        XCTAssertFalse(GalleryThumbnails.canReuseThumbnails(current, for: [second, first]))
        XCTAssertFalse(GalleryThumbnails.canReuseThumbnails(current, for: [second]))
        XCTAssertFalse(GalleryThumbnails.canReuseThumbnails(current, for: [first, second, replacement]))
        XCTAssertFalse(GalleryThumbnails.canReuseThumbnails(current, for: []))
    }

    func testUnchangedThumbnailStripStillPublishesEachRevision() throws {
        let thumbs = GalleryThumbnails()
        let document = try LoomScreenSource.bundled(id: "gallery.controls", bundle: .module).bundledDocument()
        let runtime = LoomRuntime(document: document, trust: .app)
        thumbs.onUpdate = { value in XCTAssertTrue(runtime.handle("stripChanged", [value])) }
        for revision in 1...3 {
            let animated = revision == 2
            thumbs.layoutItems(with: [], selectedIndex: revision, animated: animated)
            _ = runtime.flush()
            XCTAssertEqual(runtime.value(of: "strip"), .record([
                "index": .int(revision), "total": .int(0), "items": .list([]), "selectedKey": .null, "revision": .int(revision), "animated": .bool(animated),
            ]))
        }
    }
}
