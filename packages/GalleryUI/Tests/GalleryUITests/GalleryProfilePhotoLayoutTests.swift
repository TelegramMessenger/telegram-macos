import AppKit
import InputDataUI
import LoomCore
import LoomAppKit; import FoundationUtils; import Colors
import XCTest
@testable import GalleryUI

final class GalleryProfilePhotoLayoutTests: XCTestCase, PageStripSource {
    private let pageFrame = CGRect(x: 0, y: 0, width: 600, height: 400)
    private var prepared: [Int] = []

    func pageIdentifier(for object: Any) -> String { String(describing: object) }
    func pageFrame(for object: Any) -> CGRect { pageFrame }
    func makePage(for identifier: String) -> HostedPage {
        let photo = GalleryPageController.makePager().view
        return GMagnifyView(photo, contentSize: pageFrame.size, progressContext: nil, navigation: nil, fillFrame: { [pageFrame] _ in pageFrame }, prevAction: {}, nextAction: {}, hasPrev: { false }, hasNext: { false }, dismiss: {})
    }
    func prepare(_ page: HostedPage, for object: Any) { if let id = object as? Int { prepared.append(id) } }
    func pageTransitionBegan() {}
    func pageSelectionChanged(to index: Int) {}
    func pageTransitionEnded() {}

    func testOpeningSecondHistoryPhotoHasAMountedGalleryPage() {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: pageFrame, styleMask: .borderless, backing: .buffered, defer: false)
        let pager = HostedPageStrip()
        let slot = GalleryPageController.makePager()
        slot.view.frame = pageFrame
        window.contentView = slot.view
        pager.install(in: slot.view, source: self, cacheLimit: 10)
        pager.arrangedObjects = [2, 3, 4]
        pager.completeTransition()
        pager.selectedIndex = 1
        pager.completeTransition()
        XCTAssertTrue(prepared.contains(3))
        XCTAssertTrue((pager.selectedPage as? GMagnifyView)?.view.window === window)
    }

    func testGalleryChromeReadsLoomMetrics() {
        let standard = GalleryChrome(tokens: .record([:]))
        XCTAssertEqual(standard.height, 150)
        XCTAssertEqual(standard.bottom, 95)
        XCTAssertEqual(standard.fade, 0.2)
        XCTAssertEqual(standard.alpha, 0.9, accuracy: 0.00001)
        let custom = GalleryChrome(tokens: .record(["viewerControlsHeight": .int(165), "viewerFade": .int(155), "viewerBackdropAlpha": .int(235)]))
        XCTAssertEqual(custom.height, 165)
        XCTAssertEqual(custom.fade, 0.155)
        XCTAssertEqual(custom.alpha, 235.0 / 255, accuracy: 0.00001)
    }

    private final class PinchEvent: NSEvent {
        override var type: NSEvent.EventType { .magnify }
        override var magnification: CGFloat { 0.5 }
        override var phase: NSEvent.Phase { .changed }
        override var locationInWindow: NSPoint { NSPoint(x: 150, y: 100) }
    }

    private final class SmartZoomEvent: NSEvent {
        override var type: NSEvent.EventType { .smartMagnify }
        override var locationInWindow: NSPoint { NSPoint(x: 150, y: 100) }
    }

    func testPinchOverPhotoSelectionOverlayZoomsOnce() {
        _ = NSApplication.shared
        let frame = NSRect(x: 0, y: 0, width: 300, height: 200)
        let photo = NSView(frame: frame)
        let page = GMagnifyView(photo, contentSize: frame.size, progressContext: nil, navigation: nil, fillFrame: { _ in frame }, prevAction: {}, nextAction: {}, hasPrev: { false }, hasNext: { false }, dismiss: {})
        page.view.frame = frame
        let overlay = NSView(frame: frame)
        page.view.addSubview(overlay)
        overlay.magnify(with: PinchEvent())
        XCTAssertEqual(page.magnify, 1.5)
        XCTAssertEqual(photo.frame.size, NSSize(width: 450, height: 300))
        photo.magnify(with: PinchEvent())
        XCTAssertEqual(page.magnify, 2)
        overlay.smartMagnify(with: SmartZoomEvent())
        XCTAssertEqual(page.magnify, 1)
    }

    func testPinchRedrawKeepsPhotoSizeAndAnchor() {
        _ = NSApplication.shared
        let base = NSSize(width: 750, height: 928)
        let photo = NSView(frame: .zero)
        let zoom = GMagnifyView.makeMagnifyView(photo, contentSize: base)
        zoom.minMagnify = 0.25
        zoom.frame = NSRect(origin: .zero, size: base)
        for factor: CGFloat in [0.51, 1.67, 0.75, 2.25] {
            zoom.add(magnify: factor - zoom.magnify, for: NSPoint(x: 215, y: 303))
            let pinched = photo.frame
            let preview = GalleryPhotoPreviewSize(base: base, magnification: zoom.magnify)
            XCTAssertEqual(preview.renderSize, NSSize(width: ceil(base.width * factor), height: ceil(base.height * factor)))
            let decoded = factor == 0.51 ? base : NSSize(width: preview.renderSize.width * 2 - 1, height: preview.renderSize.height * 2)
            let correction = preview.correctedSize(decoded: decoded, scale: 2)
            XCTAssertNil(correction)
            zoom.contentSize = correction ?? preview.base
            XCTAssertEqual(photo.frame, pinched)
        }
    }

    func testPhotoPreviewOnlyCorrectsRealAspectChangesAtNaturalZoom() {
        let base = NSSize(width: 600, height: 800)
        let preview = GalleryPhotoPreviewSize(base: base, magnification: 1)
        XCTAssertNil(preview.correctedSize(decoded: NSSize(width: 1199, height: 1600), scale: 2))
        XCTAssertEqual(preview.correctedSize(decoded: NSSize(width: 400, height: 300), scale: 2), NSSize(width: 800, height: 600))
        let rotated = GalleryPhotoPreviewSize(base: NSSize(width: 800, height: 600), magnification: 2)
        XCTAssertEqual(rotated.renderSize, NSSize(width: 1600, height: 1200))
        XCTAssertEqual(rotated.base, NSSize(width: 800, height: 600))
        let small = GalleryPhotoPreviewSize(base: NSSize(width: 400, height: 200), magnification: 8)
        XCTAssertEqual(small.renderSize, NSSize(width: 3200, height: 1600))
        let large = GalleryPhotoPreviewSize(base: NSSize(width: 2100, height: 1400), magnification: 8)
        XCTAssertEqual(large.renderSize, NSSize(width: 8192, height: 5461))
        let further = GalleryPhotoPreviewSize(base: NSSize(width: 2100, height: 1400), magnification: 16)
        XCTAssertEqual(further.renderSize, large.renderSize)
        XCTAssertLessThanOrEqual(max(further.renderSize.width, further.renderSize.height), 8192)
    }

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

    func testGalleryZoomTracksTheCurrentTileInPagerCoordinates() throws {
        _ = NSApplication.shared
        let source = NSWindow(contentRect: NSRect(x: 150, y: 140, width: 400, height: 400), styleMask: .borderless, backing: .buffered, defer: false)
        let target = NSWindow(contentRect: NSRect(x: 50, y: 60, width: 600, height: 550), styleMask: .borderless, backing: .buffered, defer: false)
        defer {
            source.orderOut(nil)
            target.orderOut(nil)
        }
        let grid = FlippedView(frame: NSRect(x: 0, y: 0, width: 400, height: 400))
        let tile = NSView(frame: NSRect(x: 30, y: 60, width: 70, height: 90))
        let slot = GalleryPageController.makePager(), pager = slot.view
        pager.frame = NSRect(x: 8, y: 12, width: 500, height: 450)
        try XCTUnwrap(source.contentView).addSubview(grid)
        grid.addSubview(tile)
        try XCTUnwrap(target.contentView).addSubview(pager)
        let anchor = InteractionContentAnchor(view: tile)
        func checkPosition() throws {
            let rect = try XCTUnwrap(anchor.resolve()?.frame(in: pager))
            let absolute = target.convertToScreen(pager.convert(rect, to: nil))
            XCTAssertEqual(absolute, source.convertToScreen(grid.convert(tile.frame, to: nil)))
        }
        try checkPosition()
        tile.setFrameOrigin(NSPoint(x: 50, y: 200))
        try checkPosition()
        tile.setFrameSize(.zero)
        XCTAssertNil(anchor.resolve()?.frame(in: pager))
        tile.setFrameSize(NSSize(width: 70, height: 90))
        tile.removeFromSuperview()
        XCTAssertNil(anchor.resolve()?.frame(in: pager))
        grid.addSubview(tile)
        pager.removeFromSuperview()
        XCTAssertNil(anchor.resolve()?.frame(in: pager))
    }

    func testGalleryPageResizeKeepsAnAutoresizingVideoAtItsFittedSize() {
        let video = NSView(frame: .zero)
        video.autoresizingMask = [.width, .height]
        let fitted = NSSize(width: 360, height: 640)
        let magnify = GMagnifyView.makeMagnifyView(video, contentSize: fitted)
        magnify.frame = NSRect(origin: .zero, size: fitted)
        magnify.frame = NSRect(x: 0, y: 0, width: 1440, height: 900)
        magnify.updateLayout(size: magnify.bounds.size, animated: false)
        XCTAssertEqual(video.frame.size, fitted)
        XCTAssertEqual(video.frame.midX, 720, accuracy: 1)
        XCTAssertEqual(video.frame.midY, 450, accuracy: 1)
    }

    func testPublicPhotoBadgeAndCaptionClearGalleryControls() throws {
        let gallery = NSView(frame: NSRect(x: 0, y: 0, width: 900, height: 600))
        let slot = GalleryPageController.makePager(), pager = slot.view
        pager.frame = gallery.bounds
        gallery.addSubview(pager)
        let controls = FlippedView(frame: NSRect(x: 0, y: 0, width: 900, height: GalleryChrome().height))
        let badge = FlippedView(frame: .zero)
        let caption = FlippedView(frame: NSRect(origin: .zero, size: GalleryCaptionScroll.panelSize(content: CGSize(width: 140, height: 20))))
        pager.addSubview(badge)
        gallery.addSubview(controls)

        let photos: [Value] = ["private", "public"].map { .record(["id": .string($0), "hasImage": .bool(true), "protected": .bool(false)]) }
        let controlsRuntime = try runtime("gallery.controls", state: [
            "phase": .string("visible"),
            "strip": .record(["items": .list(photos), "selectedKey": .string("private"), "revision": .int(1), "animated": .bool(false)]),
        ])
        let stripFrame = try frame("thumbs", in: controlsRuntime, hostedBy: controls, relativeTo: pager)
        XCTAssertEqual(stripFrame.height, 80)
        XCTAssertGreaterThan(stripFrame.width, 0)

        let badgeRuntime = try runtime("gallery.public-photo", state: ["avatar": .string("peer:1")])
        let badgeSize = LayoutEngine(measurer: Measurer()).size(badgeRuntime.root, CGSize(width: CGFloat.infinity, height: CGFloat.infinity))
        badge.setFrameSize(badgeSize)
        GalleryControlsOverlayLayout.place(badge: badge, caption: nil, in: slot, above: controls)
        let badgeFrame = try frame("publicPhotoBadge", in: badgeRuntime, hostedBy: badge, relativeTo: pager)
        XCTAssertGreaterThan(badgeFrame.minY, stripFrame.maxY)
        XCTAssertEqual(badgeFrame.midX, stripFrame.midX, accuracy: 1)
        XCTAssertTrue(gallery.hitTest(NSPoint(x: badgeFrame.midX, y: badgeFrame.midY)) === badge)

        pager.addSubview(caption)
        GalleryControlsOverlayLayout.place(badge: badge, caption: caption, in: slot, above: controls)
        XCTAssertGreaterThan(caption.frame.minY, badge.frame.maxY)

        badge.removeFromSuperview()
        GalleryControlsOverlayLayout.place(badge: nil, caption: caption, in: slot, above: controls)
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
        GalleryControlsOverlayLayout.place(badge: badge, caption: nil, in: slot, above: controls)
        XCTAssertGreaterThan(badge.frame.minY, controls.convert(controls.bounds, to: pager).maxY)
    }
}
