#if os(macOS)
import AppKit
#endif
import FoundationUtils
import GalleryRecognition
import InputDataUI
import LoomCore
import LoomSignalBridge
import LoomUI
import PlatformServices
import SwiftSignalKit
import XCTest
@testable import GalleryUI

final class GalleryProfilePhotoLayoutTests: XCTestCase, PageStripSource {
    private let pageFrame = CGRect(x: 0, y: 0, width: 600, height: 400)
    private var prepared: [Int] = []

    func pageIdentifier(for object: Any) -> String { String(describing: object) }
    func pageFrame(for object: Any) -> CGRect { pageFrame }
    func makePage(for identifier: String) -> HostedPage {
        let photo = GalleryPageController.makePager().view
        return GMagnifyView(photo, contentSize: pageFrame.size, progressContext: nil, navigation: nil, fillFrame: { [pageFrame] _ in pageFrame })
    }
    func prepare(_ page: HostedPage, for object: Any) { if let id = object as? Int { prepared.append(id) } }
    func pageTransitionBegan() {}
    func pageSelectionChanged(to index: Int) {}
    func pageTransitionEnded() {}

    func testOpeningSecondHistoryPhotoHasAMountedGalleryPage() {
        let window = Hosts.current.popupWindow(pageFrame)
        let pager = Hosts.current.pageStrip()
        let slot = GalleryPageController.makePager()
        slot.view.frame = pageFrame
        window.contentHost?.attachSlot(slot.view, below: nil)
        pager.install(in: slot.view, source: self, cacheLimit: 10)
        pager.arrangedObjects = [2, 3, 4]
        pager.completeTransition()
        pager.selectedIndex = 1
        pager.completeTransition()
        XCTAssertTrue(prepared.contains(3))
        XCTAssertTrue((pager.selectedPage as? GMagnifyView)?.view.hostWindow === window)
    }

    func testGalleryChromeReadsLoomMetrics() {
        let standard = GalleryChrome(tokens: .record([:]))
        XCTAssertEqual(standard.height, 150)
        XCTAssertEqual(standard.bottom, 95)
        XCTAssertEqual(standard.alpha, 0.9, accuracy: 0.00001)
        let custom = GalleryChrome(tokens: .record(["viewerControlsHeight": .int(165), "viewerFade": .int(155), "viewerBackdropAlpha": .int(235)]))
        XCTAssertEqual(custom.height, 165)
        XCTAssertEqual(custom.alpha, 235.0 / 255, accuracy: 0.00001)
    }

    #if os(macOS)
    func testTheDarkBackgroundLiesUnderThePagesAndTakesNoClicks() throws {
        let size = CGSize(width: 400, height: 300), chrome = GalleryChrome(size: size), pager = GalleryPageController.makePager().view, backdrop = try XCTUnwrap(chrome.backdrop)
        let first = LoomHostView(frame: CGRect(x: 0, y: 0, width: 50, height: 50)), next = LoomHostView(frame: first.frame)
        pager.frame = CGRect(origin: .zero, size: size)
        pager.addSubview(first)
        chrome.install(in: pager)
        pager.addSubview(next)
        XCTAssertEqual(pager.subviews.count, 3)
        XCTAssertTrue(pager.subviews.first?.layer === backdrop.layer.superlayer)
        XCTAssertEqual(pager.subviews.first?.frame, pager.bounds)
        XCTAssertEqual(backdrop.layer.frame, pager.bounds)
        XCTAssertTrue(pager.hitTest(CGPoint(x: 200, y: 150)) === pager)
    }

    func testThePictureFliesInOnePieceWhicheverWayTheHostCounts() throws {
        for flipped in [false, true] {
            let host = LoomLayerSlot(flipped: flipped).view, photo = CGRect(x: 20, y: 30, width: 200, height: 100), page = CGRect(x: 100, y: 80, width: 400, height: 300)
            host.frame = CGRect(x: 0, y: 0, width: 600, height: 500)
            func middle(_ frame: CGRect) -> CGPoint { CGPoint(x: frame.midX, y: flipped ? frame.midY : host.bounds.height - frame.midY) }
            for (from, to, opening) in [(photo, page, true), (page, photo, false)] {
                let flight = GalleryPageController.flight(in: host, from: from, to: to, opening: opening), morph = try makePage("gallery.morph")
                XCTAssertTrue(morph.runtime.handle("run", flight.run))
                morph.updateNow()
                func path(_ id: String, of frame: CGRect) throws -> [CGRect] {
                    let tracks = try XCTUnwrap(morph.element(id: id)?.style.keyframes).values, start = middle(frame)
                    return try (0 ..< 61).map { index in
                        func value(_ name: String) throws -> Double { try XCTUnwrap(tracks[name])[index] }
                        return try CGRect(x: start.x + value("x"), y: start.y + value("y"), width: frame.width * value("scaleX"), height: frame.height * value("scaleY"))
                    }
                }
                let pages = try path("galleryMorphPage", of: to), copies = try path("galleryMorphCopy", of: flight.copy)
                for (rect, expected) in [(copies[0], from), (copies[60], to)] {
                    XCTAssertEqual(rect.minX, middle(expected).x, accuracy: 0.01)
                    XCTAssertEqual(rect.minY, middle(expected).y, accuracy: 0.01, "flipped \(flipped) opening \(opening)")
                }
                for (page, copy) in zip(pages, copies) {
                    XCTAssertEqual(page.minX, copy.minX, accuracy: 0.01)
                    XCTAssertEqual(page.minY, copy.minY, accuracy: 0.01, "flipped \(flipped) opening \(opening)")
                    XCTAssertEqual(page.width, copy.width, accuracy: 0.01)
                    XCTAssertEqual(page.height, copy.height, accuracy: 0.01)
                }
            }
        }
    }

    func testPinchOverPhotoSelectionOverlayZoomsOnce() {
        final class PinchEvent: NSEvent {
            override var type: NSEvent.EventType { .magnify }
            override var magnification: CGFloat { 0.5 }
            override var phase: NSEvent.Phase { .changed }
            override var locationInWindow: NSPoint { NSPoint(x: 150, y: 100) }
        }
        final class SmartZoomEvent: NSEvent {
            override var type: NSEvent.EventType { .smartMagnify }
            override var locationInWindow: NSPoint { NSPoint(x: 150, y: 100) }
        }
        _ = NSApplication.shared
        let frame = NSRect(x: 0, y: 0, width: 300, height: 200)
        let photo = NSView(frame: frame)
        let page = GMagnifyView(photo, contentSize: frame.size, progressContext: nil, navigation: nil, fillFrame: { _ in frame })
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
    #endif

    func testTheRecognitionLayerStaysOnAPhotoThatChangesItsShape() {
        let page = GMagnifyView(LoomHostView(frame: .zero), contentSize: CGSize(width: 400, height: 200), progressContext: nil, navigation: nil, fillFrame: { [pageFrame] _ in pageFrame })
        page.recognition = GalleryRecognition(environment: LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }, engine: nil, photo: .never(), magnify: .never(), isVisible: .never(), loaded: .never(),
                                              allowsTranslation: { _ in false }, translate: { _, _, _ in .never() })
        page.view.frame = pageFrame
        page.view.layoutSubtreeIfNeeded()
        for (size, photo) in [(CGSize(width: 400, height: 200), CGRect(x: 100, y: 100, width: 400, height: 200)), (CGSize(width: 200, height: 400), CGRect(x: 200, y: 0, width: 200, height: 400))] {
            page.contentSize = size
            XCTAssertEqual(page.recognition?.view.frame, photo, "\(size)")
        }
    }

    func testPinchRedrawKeepsPhotoSizeAndAnchor() {
        let base = CGSize(width: 750, height: 928)
        let photo = LoomHostView(frame: .zero)
        let zoom = GMagnifyView.makeMagnifyView(photo, contentSize: base)
        zoom.minMagnify = 0.25
        zoom.frame = CGRect(origin: .zero, size: base)
        for factor: CGFloat in [0.51, 1.67, 0.75, 2.25] {
            zoom.add(magnify: factor - zoom.magnify, for: CGPoint(x: 215, y: 303))
            let pinched = photo.frame
            let preview = GalleryPhotoPreviewSize(base: base, magnification: zoom.magnify)
            XCTAssertEqual(preview.renderSize, CGSize(width: ceil(base.width * factor), height: ceil(base.height * factor)))
            let decoded = factor == 0.51 ? base : CGSize(width: preview.renderSize.width * 2 - 1, height: preview.renderSize.height * 2)
            let correction = preview.correctedSize(decoded: decoded, scale: 2)
            XCTAssertNil(correction)
            zoom.contentSize = correction ?? preview.base
            XCTAssertEqual(photo.frame, pinched)
        }
    }

    func testPhotoPreviewOnlyCorrectsRealAspectChangesAtNaturalZoom() {
        let base = CGSize(width: 600, height: 800)
        let preview = GalleryPhotoPreviewSize(base: base, magnification: 1)
        XCTAssertNil(preview.correctedSize(decoded: CGSize(width: 1199, height: 1600), scale: 2))
        XCTAssertEqual(preview.correctedSize(decoded: CGSize(width: 400, height: 300), scale: 2), CGSize(width: 800, height: 600))
        let rotated = GalleryPhotoPreviewSize(base: CGSize(width: 800, height: 600), magnification: 2)
        XCTAssertEqual(rotated.renderSize, CGSize(width: 1600, height: 1200))
        XCTAssertEqual(rotated.base, CGSize(width: 800, height: 600))
        let small = GalleryPhotoPreviewSize(base: CGSize(width: 400, height: 200), magnification: 8)
        XCTAssertEqual(small.renderSize, CGSize(width: 3200, height: 1600))
        let large = GalleryPhotoPreviewSize(base: CGSize(width: 2100, height: 1400), magnification: 8)
        XCTAssertEqual(large.renderSize, CGSize(width: 8192, height: 5461))
        let further = GalleryPhotoPreviewSize(base: CGSize(width: 2100, height: 1400), magnification: 16)
        XCTAssertEqual(further.renderSize, large.renderSize)
        XCTAssertLessThanOrEqual(max(further.renderSize.width, further.renderSize.height), 8192)
    }

    private let publicPhotoTitle = "публічне фото"

    private func makePage(_ id: String, state: [String: Value] = [:]) throws -> LoomLayerHost {
        let document = try LoomScreenSource.bundled(id: id, bundle: .module).bundledDocument()
        let title = publicPhotoTitle
        let context = LoomUIContext(theme: .light, localize: { $0 == "Gallery.PublicPhoto" ? title : $0 })
        return LoomLayerHost(document: document, context: context, initialState: state, trust: .app)
    }

    private func frame(_ id: String, in page: LoomLayerHost, hostedBy view: LoomPlatformView, relativeTo pager: LoomPlatformView) throws -> CGRect {
        page.size = view.bounds.size
        page.updateNow()
        return view.convert(page.frame(of: try XCTUnwrap(page.element(id: id))), to: pager)
    }

    private func pagerOverTile() throws -> (grid: LoomHostView, tile: LoomHostView, pager: LoomPlatformView) {
        let source = Hosts.current.popupWindow(CGRect(x: 150, y: 140, width: 400, height: 400))
        let target = Hosts.current.popupWindow(CGRect(x: 50, y: 60, width: 600, height: 550))
        addTeardownBlock { [source, target].forEach { $0.orderOut(nil) } }
        let grid = LoomHostView(frame: CGRect(x: 0, y: 0, width: 400, height: 400)), tile = LoomHostView(frame: CGRect(x: 30, y: 60, width: 70, height: 90))
        let pager = GalleryPageController.makePager().view
        pager.frame = CGRect(x: 8, y: 12, width: 500, height: 450)
        try XCTUnwrap(source.contentHost).attachSlot(grid, below: nil)
        grid.addSubview(tile)
        try XCTUnwrap(target.contentHost).attachSlot(pager, below: nil)
        return (grid, tile, pager)
    }

    func testThePhotoOfTheChatLiesOverTheDimmerUntilTheBigOneIsThere() throws {
        let (_, tile, pager) = try pagerOverTile(), anchor = InteractionContentAnchor(view: tile), place = try XCTUnwrap(anchor.resolve()?.frame(in: pager))
        for (picture, flies) in [(LoomImage(size: tile.frame.size), true), (nil, false)] {
            let big = Promise<GPreviewValue>()
            var handed: [LoomPlatformView?] = []
            let wait = GalleryPageController.cover(anchor, in: pager, until: big.get()) { handed.append($1) }
            let copy = try XCTUnwrap(pager.subviews.last)
            XCTAssertEqual(copy.frame, place)
            XCTAssertTrue(handed.isEmpty)
            big.set(.single(.image(picture, nil)))
            XCTAssertEqual(handed, [flies ? copy : nil])
            XCTAssertEqual(pager.subviews, flies ? [copy] : [])
            copy.removeFromSuperview()
            wait.dispose()
        }
        tile.removeFromSuperview()
        GalleryPageController.cover(anchor, in: pager, until: .single(.image(LoomImage(size: place.size), nil))) { XCTAssertNil($1) }.dispose()
        XCTAssertTrue(pager.subviews.isEmpty)
    }

    func testGalleryZoomTracksTheCurrentTileInPagerCoordinates() throws {
        let (grid, tile, pager) = try pagerOverTile(), source = try XCTUnwrap(grid.window), target = try XCTUnwrap(pager.window)
        let anchor = InteractionContentAnchor(view: tile)
        func checkPosition() throws {
            let rect = try XCTUnwrap(anchor.resolve()?.frame(in: pager))
            let absolute = target.convertToScreen(pager.convert(rect, to: nil))
            XCTAssertEqual(absolute, source.convertToScreen(grid.convert(tile.frame, to: nil)))
        }
        try checkPosition()
        tile.setFrameOrigin(CGPoint(x: 50, y: 200))
        try checkPosition()
        tile.setFrameSize(.zero)
        XCTAssertNil(anchor.resolve()?.frame(in: pager))
        tile.setFrameSize(CGSize(width: 70, height: 90))
        tile.removeFromSuperview()
        XCTAssertNil(anchor.resolve()?.frame(in: pager))
        grid.addSubview(tile)
        pager.removeFromSuperview()
        XCTAssertNil(anchor.resolve()?.frame(in: pager))
    }

    func testGalleryPageResizeKeepsAnAutoresizingVideoAtItsFittedSize() {
        let video = LoomHostView(frame: .zero)
        video.autoresizingMask = [.width, .height]
        let fitted = CGSize(width: 360, height: 640)
        let magnify = GMagnifyView.makeMagnifyView(video, contentSize: fitted)
        magnify.frame = CGRect(origin: .zero, size: fitted)
        magnify.frame = CGRect(x: 0, y: 0, width: 1440, height: 900)
        magnify.updateLayout(size: magnify.bounds.size, animated: false)
        XCTAssertEqual(video.frame.size, fitted)
        XCTAssertEqual(video.frame.midX, 720, accuracy: 1)
        XCTAssertEqual(video.frame.midY, 450, accuracy: 1)
    }

    func testPublicPhotoBadgeAndCaptionClearGalleryControls() throws {
        try checkOverlays(in: GalleryPageController.makePager(), of: LoomLayerSlot(flipped: false, interactive: true))
    }

    func testOverlaysStayAboveTheControlsWhenTheTopIsZero() throws {
        try checkOverlays(in: LoomLayerSlot(flipped: true, interactive: true), of: LoomLayerSlot(flipped: true, interactive: true))
    }

    private func checkOverlays(in slot: LoomLayerSlot, of window: LoomLayerSlot) throws {
        let gallery = window.view, pager = slot.view, root = LoomLayerSlot(flipped: window.view.isFlipped).view
        gallery.frame = CGRect(x: 0, y: 0, width: 900, height: 600)
        root.frame = gallery.frame
        root.addSubview(gallery)
        pager.frame = gallery.bounds
        func raised(_ frame: CGRect) -> CGRect { pager.measuredFromBottom(frame) }
        gallery.addSubview(pager)
        let controls = LoomHostView(frame: raised(CGRect(x: 0, y: 0, width: 900, height: GalleryChrome().height)))
        let navigation = LoomHostView(frame: pager.bounds)
        let caption = LoomHostView(frame: pager.bounds)
        gallery.addSubview(controls)
        gallery.addSubview(navigation)

        let photos: [Value] = ["private", "public"].map { .record(["id": .string($0), "hasImage": .bool(true), "protected": .bool(false)]) }
        let controlsPage = try makePage("gallery.controls", state: [
            "phase": .string("visible"),
            "strip": .record(["items": .list(photos), "selectedKey": .string("private"), "revision": .int(1), "animated": .bool(false)]),
        ])
        let stripFrame = raised(try frame("thumbs", in: controlsPage, hostedBy: controls, relativeTo: pager))
        XCTAssertEqual(stripFrame.height, 80)
        XCTAssertGreaterThan(stripFrame.width, 0)

        let badgePage = try makePage("gallery.navigation", state: ["controlsHeight": .double(Double(controls.frame.height)), "publicPhoto": .string("peer:1")])
        let badgeFrame = try frame("publicPhotoBadge", in: badgePage, hostedBy: navigation, relativeTo: pager)
        XCTAssertGreaterThan(raised(badgeFrame).minY, stripFrame.maxY)
        XCTAssertEqual(badgeFrame.midX, stripFrame.midX, accuracy: 1)
        XCTAssertTrue(gallery.hitTest(CGPoint(x: badgeFrame.midX, y: badgeFrame.midY)) === navigation)

        pager.addSubview(caption)
        let captionPage = try makePage("gallery.caption", state: [:])
        func present(hasBadge: Bool) throws {
            _ = captionPage.runtime.handle("present", [.list([.record([
                "key": .string("photo"), "id": .string("captionSection.photo"), "index": .int(0), "textId": .string("caption.photo"), "text": .list([.record(["text": .string(publicPhotoTitle)])]),
                "width": .double(140), "height": .double(20), "textWidth": .double(140), "textHeight": .double(20),
                "quote": .bool(false), "collapsed": .bool(false), "headers": .list([]), "spoken": .string(publicPhotoTitle),
            ])]), .record(["controls": .double(Double(raised(controls.frame).maxY)), "badge": .bool(hasBadge), "photo": .bool(true), "strip": .int(2)])])
        }
        try present(hasBadge: true)
        let box = try frame("captionBox", in: captionPage, hostedBy: caption, relativeTo: pager)
        XCTAssertEqual(box.size, CGSize(width: 150, height: 30))
        XCTAssertGreaterThan(raised(box).minY, raised(badgeFrame).maxY)

        try present(hasBadge: false)
        let captionFrame = raised(try frame("captionContent", in: captionPage, hostedBy: caption, relativeTo: pager))
        XCTAssertGreaterThan(captionFrame.minY, stripFrame.maxY)

        controlsPage.runtime.set("strip", .record(["items": .list([]), "selectedKey": .null, "revision": .int(2), "animated": .bool(false)]))
        XCTAssertEqual(try frame("thumbs", in: controlsPage, hostedBy: controls, relativeTo: pager).width, 0)
        XCTAssertGreaterThan(raised(badgeFrame).minY, raised(controls.convert(controls.bounds, to: pager)).maxY)
    }
}
