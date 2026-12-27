import XCTest
import InputDataUI
import LoomCore
import LoomUI
import UITestSupport
@testable import GalleryUI

private final class HostWithoutView: LoomHost {
    var frame = CGRect(x: 0, y: 0, width: 40, height: 30)
    var bounds: CGRect { CGRect(origin: .zero, size: frame.size) }
    var isHidden = false
    let childHosts: [LoomHost] = []
    func removeFromSuperview() {}
}

final class GalleryLoomScreensTests: XCTestCase {
    func testAPageKeepsItsViewAndAnswersForAHostWithoutOne() {
        let content = LoomHostView(frame: .zero)
        XCTAssertTrue(GMagnifyView.makeMagnifyView(content, contentSize: CGSize(width: 40, height: 30)).contentView === content)
        XCTAssertEqual(GMagnifyView.makeMagnifyView(HostWithoutView(), contentSize: CGSize(width: 40, height: 30)).contentSize, CGSize(width: 40, height: 30))
    }

    func testTheMenuOpensOnEveryPartOfThePictureButNotBesideIt() {
        let window = TestWindow.make(CGSize(width: 400, height: 300)), frame = CGRect(x: 0, y: 0, width: 400, height: 300)
        let content = LoomHostView(frame: .zero), player = LoomHostView(frame: CGRect(x: 0, y: 0, width: 100, height: 75))
        content.addSubview(player)
        let page = GMagnifyView(content, contentSize: CGSize(width: 200, height: 150), progressContext: nil, navigation: nil, fillFrame: { _ in frame }, prevAction: {}, nextAction: {}, hasPrev: { false }, hasNext: { false }, dismiss: {})
        page.view.frame = frame
        window.contentHost?.attachSlot(page.view, below: nil)
        page.view.layoutSubtreeIfNeeded()
        for (host, point, opens) in [(player, CGPoint(x: 50, y: 40), true), (content, CGPoint(x: 150, y: 120), true), (page.view, CGPoint(x: 10, y: 10), false)] {
            XCTAssertEqual(page.opensMenu(at: host.convert(point, to: nil)), opens, "\(point)")
        }
    }

    func testChromeImagesLoadOnlyTheRequestedArtwork() throws {
        let pixel = try XCTUnwrap(LoomBitmap.image([0, 0, 0, 255], width: 1, height: 1, bytesPerRow: 4, space: LoomRasterSpace.sRGB))
        var loads = 0
        let images = GalleryChromeImages(["play": { loads += 1; return pixel }])
        XCTAssertTrue(images.handles("play"))
        XCTAssertFalse(images.handles("missing"))
        XCTAssertNil(images.loadImage("missing", size: .zero, scale: 1) { _, _ in XCTFail() })
        XCTAssertEqual(loads, 0)
        var received: LoomPixelImage?
        XCTAssertNil(images.loadImage("play", size: .zero, scale: 2) { image, animated in
            received = image
            XCTAssertFalse(animated)
        })
        XCTAssertTrue(received === pixel)
        XCTAssertEqual(loads, 1)
    }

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
