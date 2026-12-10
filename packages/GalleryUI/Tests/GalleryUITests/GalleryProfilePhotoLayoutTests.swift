import AppKit
import InputDataUI
import LoomCore
import XCTest
@testable import GalleryUI

final class GalleryProfilePhotoLayoutTests: XCTestCase {
    private final class FlippedView: NSView {
        override var isFlipped: Bool { true }
    }

    private final class Measurer: TextMeasurer {
        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize {
            CGSize(width: min(maxWidth, CGFloat(element.style.text.count * 7)), height: 16)
        }

        func imageSize(_ element: Element) -> CGSize { CGSize(width: 20, height: 20) }
    }

    private let publicPhotoTitle = "публічне фото"

    private func runtime(_ id: String, state: [String: Value] = [:]) throws -> LoomRuntime {
        let document = try LoomScreenSource.bundled(id: id, bundle: .module).bundledDocument()
        return LoomRuntime(document: document, environment: DefaultEnvironment(strings: ["Gallery.PublicPhoto": publicPhotoTitle]),
            initialState: state, trust: .app)
    }

    private func frame(_ id: String, in runtime: LoomRuntime, hostedBy view: NSView, relativeTo pager: NSView) throws -> CGRect {
        func find(_ element: Element, origin: CGPoint) -> CGRect? {
            let frame = element.frame.offsetBy(dx: origin.x, dy: origin.y)
            if element.style.id == id { return frame }
            return element.layoutChildren.lazy.compactMap { find($0, origin: frame.origin) }.first
        }

        _ = runtime.flush()
        LayoutEngine(measurer: Measurer()).layout(runtime.root, in: view.bounds.size)
        return view.convert(try XCTUnwrap(find(runtime.root, origin: .zero)), to: pager)
    }

    func testPublicPhotoBadgeAndCaptionClearGalleryControls() throws {
        let gallery = NSView(frame: NSRect(x: 0, y: 0, width: 900, height: 600))
        let pager = GalleryPageView()
        pager.frame = gallery.bounds
        gallery.addSubview(pager)
        let controls = FlippedView(frame: NSRect(x: 0, y: 0, width: 900, height: GalleryControlsLoomLibrary.height))
        let badge = FlippedView(frame: .zero)
        let caption = FlippedView(frame: NSRect(origin: .zero, size: GalleryCaptionScroll.panelSize(content: CGSize(width: 140, height: 20))))
        pager.addSubview(badge)
        gallery.addSubview(controls)

        let photos: [Value] = ["private", "public"].map { .record(["id": .string($0), "hasImage": .bool(true), "protected": .bool(false)]) }
        let controlsRuntime = try runtime("gallery.controls", state: [
            "data": .record(["phase": .string("in")]),
            "strip": .record(["items": .list(photos), "selectedKey": .string("private"), "revision": .int(1), "animated": .bool(false)]),
        ])
        let stripFrame = try frame("thumbs", in: controlsRuntime, hostedBy: controls, relativeTo: pager)
        XCTAssertEqual(stripFrame.height, 80)
        XCTAssertGreaterThan(stripFrame.width, 0)

        let badgeRuntime = try runtime("gallery.public-photo", state: ["avatar": .string("peer:1")])
        let badgeSize = LayoutEngine(measurer: Measurer()).size(badgeRuntime.root, CGSize(width: CGFloat.infinity, height: CGFloat.infinity))
        badge.setFrameSize(badgeSize)
        GalleryControlsOverlayLayout.place(badge: badge, caption: nil, in: pager, above: controls)
        let badgeFrame = try frame("publicPhotoBadge", in: badgeRuntime, hostedBy: badge, relativeTo: pager)
        XCTAssertGreaterThan(badgeFrame.minY, stripFrame.maxY)
        XCTAssertEqual(badgeFrame.midX, stripFrame.midX, accuracy: 1)
        XCTAssertTrue(gallery.hitTest(NSPoint(x: badgeFrame.midX, y: badgeFrame.midY)) === badge)

        pager.addSubview(caption)
        GalleryControlsOverlayLayout.place(badge: badge, caption: caption, in: pager, above: controls)
        XCTAssertGreaterThan(caption.frame.minY, badge.frame.maxY)

        badge.removeFromSuperview()
        GalleryControlsOverlayLayout.place(badge: nil, caption: caption, in: pager, above: controls)
        let captionRuntime = try runtime("gallery.caption", state: ["caption": .record([
            "blocks": .list([]), "photo": .list([.record(["text": .string(publicPhotoTitle)])]),
            "photoWidth": .double(140), "photoHeight": .double(20), "spoken": .string(publicPhotoTitle),
        ])])
        let captionFrame = try frame("captionPhoto", in: captionRuntime, hostedBy: caption, relativeTo: pager)
        XCTAssertGreaterThan(captionFrame.minY, stripFrame.maxY)

        controlsRuntime.set("strip", .record(["items": .list([]), "selectedKey": .null, "revision": .int(2), "animated": .bool(false)]))
        XCTAssertEqual(try frame("thumbs", in: controlsRuntime, hostedBy: controls, relativeTo: pager).width, 0)
        caption.removeFromSuperview()
        pager.addSubview(badge)
        GalleryControlsOverlayLayout.place(badge: badge, caption: nil, in: pager, above: controls)
        XCTAssertGreaterThan(badge.frame.minY, controls.convert(controls.bounds, to: pager).maxY)
    }
}
