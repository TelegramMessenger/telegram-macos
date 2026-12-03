import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomUI
import LoomTelegram

final class GalleryChromeFlowTests: XCTestCase {
    private func document(_ id: String) throws -> Document {
        var packages = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { packages.deleteLastPathComponent() }
        let file = packages.appendingPathComponent("GalleryUI/Sources/GalleryUI/Loom/\(id).loom")
        let source = try String(contentsOf: file, encoding: .utf8)
        return try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, trust: .app)
    }

    private func arrows(prev: Bool, next: Bool, showPrev: Bool, showNext: Bool) -> Value {
        .record([
            "prev": .bool(prev),
            "next": .bool(next),
            "showPrev": .bool(showPrev),
            "showNext": .bool(showNext),
            "animated": .bool(false),
            "prevWidth": .double(20),
            "prevHeight": .double(30),
            "nextWidth": .double(22),
            "nextHeight": .double(32),
        ])
    }

    func testPublicPhotoBadgeKeepsBetaGeometryPressAndAccessibility() throws {
        let document = try document("gallery.public-photo")
        let context = LoomUIContext(theme: .dark, localize: { _ in "public photo" })
        let view = LoomView(document: document, context: context, initialState: ["avatar": .string("peer:1")], frame: NSRect(x: 0, y: 0, width: 200, height: 30), trust: .app)
        let size = LoomMenuLayout.naturalSize(view)
        view.setFrameSize(size)
        view.updateNow()

        let badge = try XCTUnwrap(view.element(id: "publicPhotoBadge"))
        let avatar = try XCTUnwrap(view.element(id: "publicPhotoAvatar"))
        let title = try XCTUnwrap(view.element(id: "publicPhotoTitle"))
        XCTAssertEqual(size.height, 30)
        XCTAssertEqual(view.absoluteFrame(avatar), CGRect(x: 5, y: 5, width: 20, height: 20))
        XCTAssertEqual(avatar.style.image, "peer:1")
        XCTAssertEqual(view.absoluteFrame(title).minX, 35)
        XCTAssertEqual(size.width, view.absoluteFrame(title).width + 50, accuracy: 0.5)
        XCTAssertEqual(badge.style.accessibilityLabel, "public photo")
        XCTAssertEqual(badge.style.accessibilityRole, "button")
        XCTAssertEqual(badge.style.pressScale, 1.03, accuracy: 0.001)

        var actions: [String] = []
        view.onEmit = { event, _ in actions.append(event) }
        view.runtime.perform(action: try XCTUnwrap(badge.style.onTap), on: badge)
        XCTAssertEqual(actions, ["open"])
    }

    func testNavigationArrowsSitInTheTwoEdgeColumnsAndFollowTheVisibilityState() throws {
        let document = try document("gallery.navigation")
        let context = LoomUIContext(theme: .dark, localize: { $0 })
        let initial = arrows(prev: true, next: true, showPrev: true, showNext: false)
        let view = LoomView(document: document, context: context, initialState: ["arrows": initial], frame: NSRect(x: 0, y: 0, width: 800, height: 600), trust: .app)
        view.backgroundToken = "clear"
        view.passesThroughUnpainted = true
        view.updateNow()

        let prev = try XCTUnwrap(view.element(id: "navigationPrev"))
        let next = try XCTUnwrap(view.element(id: "navigationNext"))
        XCTAssertEqual(view.absoluteFrame(prev), CGRect(x: 0, y: 0, width: 60, height: 600))
        XCTAssertEqual(view.absoluteFrame(next), CGRect(x: 740, y: 0, width: 60, height: 600))

        let prevImage = try XCTUnwrap(view.element(id: "navigationPrevImage"))
        let nextImage = try XCTUnwrap(view.element(id: "navigationNextImage"))
        XCTAssertEqual(prevImage.style.image, "galleryNavigation:prev")
        XCTAssertEqual(nextImage.style.image, "galleryNavigation:next")
        XCTAssertEqual(view.absoluteFrame(prevImage), CGRect(x: 20, y: 285, width: 20, height: 30))
        XCTAssertEqual(view.absoluteFrame(nextImage), CGRect(x: 759, y: 284, width: 22, height: 32))
        XCTAssertEqual(prevImage.style.opacity, 1)
        XCTAssertEqual(nextImage.style.opacity, 0)

        XCTAssertEqual(prev.style.accessibilityLabel, "VoiceOver.Common.Previous")
        XCTAssertEqual(prev.style.accessibilityRole, "button")
        XCTAssertEqual(next.style.accessibilityLabel, "VoiceOver.Common.Next")

        var actions: [String] = []
        view.onEmit = { event, _ in actions.append(event) }
        view.runtime.perform(action: try XCTUnwrap(prev.style.onTap), on: prev)
        view.runtime.perform(action: try XCTUnwrap(next.style.onTap), on: next)
        XCTAssertEqual(actions, ["prev", "next"])

        XCTAssertFalse(view.takesClick(at: CGPoint(x: 30, y: 300)))
        XCTAssertFalse(view.takesClick(at: CGPoint(x: 770, y: 300)))
        XCTAssertFalse(view.takesClick(at: CGPoint(x: 400, y: 300)))

        view.runtime.set("arrows", arrows(prev: false, next: true, showPrev: false, showNext: true))
        view.updateNow()
        XCTAssertNil(view.element(id: "navigationPrevImage"))
        XCTAssertEqual(view.element(id: "navigationNextImage")?.style.opacity, 1)
        XCTAssertEqual(view.element(id: "navigationPrev")?.style.accessibilityRole, "none")
        XCTAssertEqual(view.element(id: "navigationNext")?.style.accessibilityRole, "button")
    }

    func testCaptionPanelLaysTheSectionSlotsAndThePhotoTextOutWithTheBetaInset() throws {
        let document = try document("gallery.caption")
        let context = LoomUIContext(theme: .dark, localize: { $0 })
        let blocks: Value = .list([
            .record(["name": .string("galleryCaption:0"), "width": .double(150), "height": .double(20)]),
            .record(["name": .string("galleryCaption:1"), "width": .double(120), "height": .double(30)]),
        ])
        let caption: Value = .record([
            "blocks": blocks,
            "photo": .list([]),
            "photoWidth": .double(0),
            "photoHeight": .double(0),
            "spoken": .string(""),
        ])
        let view = LoomView(document: document, context: context, initialState: ["caption": caption], frame: NSRect(x: 0, y: 0, width: 160, height: 80), trust: .app)
        view.backgroundToken = "clear"
        view.updateNow()

        let root = try XCTUnwrap(view.element(id: "caption"))
        XCTAssertEqual(view.absoluteFrame(root), CGRect(x: 0, y: 0, width: 160, height: 80))
        let first = try XCTUnwrap(view.element(id: "captionBlock.galleryCaption:0"))
        let second = try XCTUnwrap(view.element(id: "captionBlock.galleryCaption:1"))
        XCTAssertEqual(view.absoluteFrame(first), CGRect(x: 5, y: 5, width: 150, height: 20))
        XCTAssertEqual(view.absoluteFrame(second), CGRect(x: 5, y: 25, width: 120, height: 30))
        XCTAssertNil(view.element(id: "captionPhoto"))
        XCTAssertEqual(view.runtime.value(of: "offset")?.asDouble ?? 0, 0)
        let box = try XCTUnwrap(view.element(id: "captionBox"))
        XCTAssertEqual(view.absoluteFrame(box), CGRect(x: 0, y: 0, width: 160, height: 80))

        view.runtime.set("box", .record(["top": .double(10), "bottom": .double(30)]))
        view.updateNow()
        XCTAssertEqual(view.absoluteFrame(try XCTUnwrap(view.element(id: "captionBox"))), CGRect(x: 0, y: 10, width: 160, height: 40))
        XCTAssertEqual(view.absoluteFrame(try XCTUnwrap(view.element(id: "captionScroll"))), CGRect(x: 0, y: 0, width: 160, height: 80))
        XCTAssertFalse(try XCTUnwrap(view.element(id: "captionScroll")).style.scrollIndicators)
        XCTAssertEqual(view.absoluteFrame(try XCTUnwrap(view.element(id: "captionBlock.galleryCaption:0"))).minY, 15)
    }

    func testCaptionPanelPhotoTextTakesItsMeasuredSizeAndSpokenValue() throws {
        let document = try document("gallery.caption")
        let context = LoomUIContext(theme: .dark, localize: { $0 })
        let caption: Value = .record([
            "blocks": .list([]),
            "photo": .list([.record(["text": .string("A photo caption")])]),
            "photoWidth": .double(150),
            "photoHeight": .double(40),
            "spoken": .string("A photo caption"),
        ])
        let view = LoomView(document: document, context: context, initialState: ["caption": caption], frame: NSRect(x: 0, y: 0, width: 160, height: 90), trust: .app)
        view.backgroundToken = "clear"
        view.updateNow()

        let photo = try XCTUnwrap(view.element(id: "captionPhoto"))
        XCTAssertEqual(view.absoluteFrame(photo), CGRect(x: 5, y: 5, width: 150, height: 40))
        XCTAssertEqual(photo.style.accessibilityRole, "staticText")
        XCTAssertEqual(photo.style.accessibilityValue, .string("A photo caption"))
    }

    func testHostedBlockFollowsTheFoldThroughTheMotionControlInsteadOfJumping() throws {
        _ = NSApplication.shared
        let document = try document("gallery.caption")
        let context = LoomUIContext(theme: .dark, localize: { $0 })
        let recorder = CaptionMotionRecorder()
        let blocks: Value = .list([
            .record(["name": .string("galleryCaption:0"), "width": .double(150), "height": .double(20)]),
        ])
        let caption: Value = .record([
            "blocks": blocks,
            "photo": .list([]),
            "photoWidth": .double(0),
            "photoHeight": .double(0),
            "spoken": .string(""),
        ])
        let rect = NSRect(x: 0, y: 0, width: 160, height: 120)
        let view = LoomView(document: document, context: context, initialState: ["caption": caption], frame: rect, media: { _, _ in recorder }, trust: .app)
        view.backgroundToken = "clear"
        view.hostedViewsFollowScroll = true
        let window = NSWindow(contentRect: rect, styleMask: [.borderless], backing: .buffered, defer: true)
        window.contentView = view
        defer { window.orderOut(nil) }
        view.updateNow()
        XCTAssertEqual(try XCTUnwrap(view.element(id: "captionBlock.galleryCaption:0")).kind, .media)
        XCTAssertEqual(view.absoluteFrame(try XCTUnwrap(view.element(id: "captionBlock.galleryCaption:0"))).minY, 5)

        recorder.moves.removeAll()
        view.runtime.animateNextFlush(0.2, curve: LoomCurve(kind: .timing("easeOut"), duration: 0.2, delay: 0))
        view.runtime.set("box", .record(["top": .double(20), "bottom": .double(0)]), animation: 0.2)
        view.updateNow()

        XCTAssertEqual(view.absoluteFrame(try XCTUnwrap(view.element(id: "captionScroll"))), CGRect(x: 0, y: 0, width: 160, height: 120))
        XCTAssertEqual(view.absoluteFrame(try XCTUnwrap(view.element(id: "captionBlock.galleryCaption:0"))).minY, 25)
        let move = try XCTUnwrap(recorder.moves.last)
        XCTAssertEqual(move.frame.minY, 25)
        XCTAssertNotNil(move.curve)
    }
}

private final class CaptionMotionRecorder: LoomNativeMotionControl {
    let view = NSView(frame: .zero)
    var moves: [(frame: CGRect, curve: LoomCurve?)] = []

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}

    func move(to frame: CGRect, curve: LoomCurve?) {
        moves.append((frame, curve))
        view.frame = frame
    }
}
