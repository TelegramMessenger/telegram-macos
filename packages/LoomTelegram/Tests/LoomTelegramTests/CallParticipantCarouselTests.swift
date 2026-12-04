import AppKit
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomUI
import XCTest

final class CallParticipantCarouselTests: XCTestCase {
    private final class PhotoMedia: LoomNativeControl {
        let view = NSView(frame: .zero)
        var source = ""

        func update(_ element: Element, theme: LoomTheme, animated: Bool) {
            source = element.style.image
        }
    }

    private func source(_ path: String) throws -> String {
        var packages = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { packages.deleteLastPathComponent() }
        return try String(contentsOf: packages.appendingPathComponent(path), encoding: .utf8)
    }

    private func document(_ source: String) throws -> Document {
        let compiled = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .app)
        return try Document(data: compiled.encoded())
    }

    private func makeCarousel(count: Int, loaded: Bool = true) throws -> (LoomView, PhotoMedia) {
        let document = try document(source("CallsUI/Sources/CallsUI/Loom/calls.participant.photos.loom"))
        let media = PhotoMedia()
        let view = LoomView(document: document, initialState: [
            "gallery": .record(["count": .int(count), "loaded": .bool(loaded)]),
        ], frame: NSRect(x: 0, y: 0, width: 190, height: 194), media: { _, _ in media }, trust: .app)
        view.updateNow()
        return (view, media)
    }

    private func tap(_ id: String, in view: LoomView) throws {
        let button = try XCTUnwrap(view.element(id: id))
        view.runtime.perform(action: try XCTUnwrap(button.style.onTap), on: button)
        view.updateNow()
    }

    func testClickAndSwipeStopAtFirstPageAndWrapFromTheEnd() throws {
        let (view, media) = try makeCarousel(count: 3)
        let carousel = try XCTUnwrap(view.element(id: "photos"))
        let swipe = try XCTUnwrap(carousel.style.onSwipe)
        try tap("previous", in: view)
        view.runtime.perform(action: swipe, on: carousel, arguments: [.int(-1)])
        view.updateNow()
        XCTAssertEqual(media.source, "participantPhoto:0:fade:true")

        try tap("next", in: view)
        XCTAssertEqual(media.source, "participantPhoto:1:pushFromRight:true")
        view.runtime.perform(action: swipe, on: carousel, arguments: [.int(1)])
        view.updateNow()
        XCTAssertEqual(media.source, "participantPhoto:2:pushFromRight:true")
        try tap("next", in: view)
        XCTAssertEqual(media.source, "participantPhoto:0:pushFromRight:true")
    }

    func testVoiceOverWrapDirectionAndMovingDotWindow() throws {
        let (view, media) = try makeCarousel(count: 10)
        let carousel = try XCTUnwrap(view.element(id: "photos"))
        let previousOrNext = try XCTUnwrap(carousel.style.onAccessibilityAction)
        view.runtime.perform(action: previousOrNext, on: carousel, arguments: [.int(0)])
        view.updateNow()
        XCTAssertEqual(media.source, "participantPhoto:9:pushFromRight:true")
        var dots: [Element] = []
        func visit(_ element: Element) {
            if element.style.accessibilityRole == "button" { dots.append(element) }
            element.children.forEach(visit)
        }
        visit(carousel)
        XCTAssertEqual(dots.count, 7)
        let firstVisibleDot = try XCTUnwrap(dots.first)
        view.runtime.perform(action: try XCTUnwrap(firstVisibleDot.style.onTap), on: firstVisibleDot)
        view.updateNow()
        XCTAssertEqual(media.source, "participantPhoto:3:pushFromLeft:true")
        XCTAssertTrue(view.runtime.handle("page", [.string("photos"), .int(9)]))
        view.updateNow()
        view.runtime.perform(action: previousOrNext, on: carousel, arguments: [.int(1)])
        view.updateNow()
        XCTAssertEqual(media.source, "participantPhoto:0:pushFromLeft:true")
    }

    func testNativeMediaMaskAndSingleVideoReplacement() throws {
        let (view, media) = try makeCarousel(count: 1, loaded: false)
        let path = try XCTUnwrap((media.view.layer?.mask as? CAShapeLayer)?.path)
        XCTAssertFalse(path.contains(CGPoint(x: 2, y: 192)))
        XCTAssertTrue(path.contains(CGPoint(x: 2, y: 2)))
        XCTAssertTrue(path.contains(CGPoint(x: 95, y: 97)))
        XCTAssertEqual(media.source, "participantPhoto:0:fade:false")
        view.runtime.set("gallery", .record(["count": .int(1), "loaded": .bool(true)]))
        view.updateNow()
        XCTAssertEqual(media.source, "participantPhoto:0:fade:true")
        XCTAssertEqual(try XCTUnwrap(view.element(id: "photos")).style.accessibilityActions, [])
    }

    func testMediaMaskIntersectsBothClippedAncestors() throws {
        let document = try document("""
        ZStack {
            ZStack {
                Media("photo").frame(width: 100, height: 100)
            }.frame(width: 100, height: 100)
                .cornerRadius(bottomLeading: 4).clip()
        }.frame(width: 100, height: 100)
            .cornerRadius(40).clip()
        """)
        let media = PhotoMedia()
        let view = LoomView(document: document, frame: CGRect(x: 0, y: 0, width: 100, height: 100),
                            media: { _, _ in media }, trust: .app)
        view.updateNow()
        let inner = try XCTUnwrap(media.view.layer?.mask as? CAShapeLayer)
        let outer = try XCTUnwrap(inner.mask as? CAShapeLayer)
        XCTAssertTrue(try XCTUnwrap(inner.path).contains(CGPoint(x: 5, y: 95)))
        XCTAssertFalse(try XCTUnwrap(outer.path).contains(CGPoint(x: 5, y: 95)))
    }

    func testMenuPhotoFillsWiderMenuWithBetaInsets() throws {
        let document = try document(source("InputDataUI/Sources/InputDataUI/Loom/ui.menu.loom"))
        let media = PhotoMedia()
        let items: [Value] = [
            .record(["row": .string("media"), "media": .record([
                "source": .string("photo"), "width": .int(190), "height": .int(194), "fillsWidth": .bool(true),
            ])]),
            .record(["title": .string(String(repeating: "W", count: 28)), "full": .bool(true)]),
        ]
        let view = LoomView(document: document, initialState: ["items": .list(items)], media: { _, _ in media }, trust: .app)
        let menu = LoomMenuLayout.measure(view, maxHeight: 600, screenHeight: 1000)
        XCTAssertGreaterThan(menu.width, 200)
        XCTAssertEqual(media.view.frame.width, menu.width - 10, accuracy: 1)
        XCTAssertEqual(media.view.frame.height, 194, accuracy: 1)
    }
}
