import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

// Legacy behaviour (S-251):
// - GalleryThumbsControl.swift:41: the current item is items[selectedIndex]; an out-of-range index selects nothing
// - GalleryThumbsControl.swift:46-52: any instant-page item shows the whole gallery
// - GalleryThumbsControl.swift:58-96: a rich message shows its contiguous run of synthetic messages (same peer and id, richText set)
// - GalleryThumbsControl.swift:97-126: an album shows its contiguous run with the same groupInfo
// - GalleryThumbsControl.swift:58: a message entry without a message, or without album/rich text, shows nothing
// - GalleryThumbsControl.swift:130-137: photo, secure-ID and direct-media galleries show every item
// - GalleryThumbsControl.swift:141-143: a single-item strip is hidden
// - GalleryThumbsControl.swift:145-165: merge insertions, deletions and updates into the ordered items exposed to the gallery (pager.thumbsControl.items)
// - GalleryThumbsControlView.swift:52-56: newly inserted photos and peer photos are fetched
// - GalleryThumbsControlView.swift:26-36,114-129: thumbnails come from chatWebpageSnippetPhoto (photo), chatMessageVideo (GIF, video), chatMessagePhoto (peer photo), with media cache; other items stay empty
// - GalleryThumbsControlView.swift:122,128: protected entries are kept out of captures
// - GalleryThumbsControlView.swift:278-316: the selected tile is 80 wide with no dimming, others are 40 wide, center-cropped and dimmed to 0.35, spaced by 4
// - GalleryThumbsControlView.swift:323-328: the selected tile is scrolled to the centre, clamped to the content
// - GalleryThumbsControlView.swift:84-89, GalleryThumbsControl.swift:156-158: a click on any tile, the selected one included, calls interactions.select(item)
// - GalleryThumbsControlView.swift:253-264: removed tiles are disabled while they fade out
// - GalleryThumbsControl.swift:176-185: an empty strip fades out and hides; a non-empty strip shows
// - GalleryThumbsControl.swift:187: afterLayoutTransition runs with the caller's animation flag and recentres the strip (GalleryModernControls)
// - GalleryPageController.swift:529: a click on a thumbnail is rejected by the pager's swipe recognizer

final class GalleryThumbsFlowTests: XCTestCase {
    private let legacyBehaviors = [
        "Hide empty, ungrouped, and single-item selections. Display each contiguous album or rich-message run in gallery order.",
        "Display the full strip for instant-page, peer photo, direct media, and secure-ID galleries.",
        "Apply insertions, deletions, and updates. Expose the same ordered items for gallery actions and complete the layout callback with the caller's animation flag.",
        "Fetch newly inserted photos and peer photos. Use image thumbnails for photos and peer photos, preview images for GIFs and videos, and an empty cell when no preview is supported.",
        "Keep protected thumbnails out of captures.",
        "Expand the selected tile, dim and center-crop its neighbors, and center the selected tile in a horizontally scrollable viewport.",
        "Forward a tap to gallery selection using the current item. Ignore removed items while they fade out. The gallery owns the next selected index.",
    ]

    private final class Feed {
        var update: ((Value) -> Void)?
        var calls: [[Value]] = []
        var controlCalls: [String] = []
        var subscriptions = 0
        private var revision = 0

        func send(_ ids: [String], selected: String = "", animated: Bool = false, protected: Set<String> = [], blank: Set<String> = []) {
            revision += 1
            update?(.record([
                "items": .list(ids.map { id in
                    .record(["id": .string(id), "image": .string(blank.contains(id) ? "" : "media:" + id), "protected": .bool(protected.contains(id))])
                }),
                "selected": .string(selected),
                "revision": .int(revision),
                "animated": .bool(animated),
            ]))
        }
    }

    private func makeRuntime(_ feed: Feed) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let file = root.appendingPathComponent("GalleryUI/Sources/GalleryUI/Loom/gallery.controls.loom")
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("galleryControls.state") { _, _, update in
            update(.record([
                "phase": .string("in"),
                "entry": .record(["kind": .string("image"), "noSave": .bool(false), "photoVideo": .bool(false)]),
                "canShare": .bool(true), "hasPeer": .bool(false), "avatar": .string(""), "name": .string(""),
                "author": .string(""), "date": .string(""), "zoomIn": .bool(true), "zoomOut": .bool(true),
            ]))
            return {}
        }
        for name in ["openInfo", "openMessage", "share", "more", "zoomIn", "zoomOut", "rotate", "fastSave", "dismiss", "close"] {
            libraries.implementAction("galleryControls.\(name)") { _, _ in feed.controlCalls.append(name) }
        }
        libraries.implementSource("galleryThumbs.state") { args, _, update in
            XCTAssertEqual(args, [])
            feed.subscriptions += 1
            feed.update = update
            return { feed.update = nil }
        }
        libraries.implementAction("galleryThumbs.select") { args, _ in feed.calls.append(args) }
        let source = try String(contentsOf: file, encoding: .utf8)
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let runtime = LoomRuntime(document: document, libraries: libraries, trust: .app)
        runtime.activateSources()
        XCTAssertEqual(feed.subscriptions, 1)
        return runtime
    }

    private func layout(_ runtime: LoomRuntime) throws -> Element {
        _ = runtime.flush()
        LayoutEngine(measurer: FixedMeasurer()).layout(runtime.root, in: CGSize(width: 900, height: 150))
        return try XCTUnwrap(find(runtime.root) { $0.kind == .hscroll })
    }

    private func find(_ element: Element, _ predicate: (Element) -> Bool) -> Element? {
        if predicate(element) { return element }
        for child in element.layoutChildren {
            if let found = find(child, predicate) { return found }
        }
        return nil
    }

    private func absoluteFrame(of target: Element, in root: Element) -> CGRect? {
        func visit(_ element: Element, _ origin: CGPoint) -> CGRect? {
            let frame = element.frame.offsetBy(dx: origin.x, dy: origin.y)
            if element === target { return frame }
            for child in element.layoutChildren {
                if let found = visit(child, frame.origin) { return found }
            }
            return nil
        }
        return visit(root, .zero)
    }

    private func cells(_ scroll: Element) -> [Element] {
        scroll.layoutChildren.filter { !$0.style.id.isEmpty }
    }

    func testVisibilityAndOrderedUpdates() throws {
        let feed = Feed()
        let runtime = try makeRuntime(feed)
        XCTAssertTrue(cells(try layout(runtime)).isEmpty, legacyBehaviors[0])
        feed.send(["one"], selected: "one")
        XCTAssertTrue(cells(try layout(runtime)).isEmpty, legacyBehaviors[0])

        feed.send(["second", "third", "fourth"], selected: "third", animated: true)
        let before = cells(try layout(runtime))
        XCTAssertEqual(before.map(\.style.id), ["second", "third", "fourth"], legacyBehaviors[0])
        XCTAssertGreaterThan(before[1].style.animation, 0, legacyBehaviors[2])

        feed.send(["first", "third", "fourth", "fifth"], selected: "third", protected: ["fourth"])
        let after = cells(try layout(runtime))
        XCTAssertEqual(after.map(\.style.id), ["first", "third", "fourth", "fifth"], legacyBehaviors[1])
        XCTAssertTrue(before[1] === after[1], legacyBehaviors[2])
        XCTAssertEqual(after[1].style.animation, 0, legacyBehaviors[2])
        XCTAssertTrue(after[2].layoutChildren[0].style.preventsCapture, legacyBehaviors[4])

        feed.send([])
        XCTAssertTrue(cells(try layout(runtime)).isEmpty, legacyBehaviors[0])
        XCTAssertEqual(feed.calls, [])
    }

    func testThumbnailImagesCropAndProtection() throws {
        let feed = Feed()
        let runtime = try makeRuntime(feed)
        feed.send(["photo", "gif", "video", "peer", "unsupported"], selected: "gif", protected: ["photo"], blank: ["unsupported"])
        let scroll = try layout(runtime)
        let thumbnails = cells(scroll)
        XCTAssertEqual(thumbnails.map(\.frame.width), [40, 80, 40, 40, 40], legacyBehaviors[5])
        XCTAssertEqual(thumbnails.map(\.frame.minX), [0, 44, 128, 172, 216], legacyBehaviors[5])
        XCTAssertEqual(scroll.contentSize, CGSize(width: 260, height: 80), legacyBehaviors[5])
        XCTAssertEqual(thumbnails.map { $0.layoutChildren[0].style.image }, ["media:photo", "media:gif", "media:video", "media:peer", ""], legacyBehaviors[3])
        XCTAssertEqual(thumbnails.map { $0.layoutChildren[0].frame.size }, Array(repeating: CGSize(width: 80, height: 80), count: 5), legacyBehaviors[3])
        XCTAssertEqual(thumbnails.map { $0.layoutChildren[0].style.offsetX }, [-20, 0, -20, -20, -20], legacyBehaviors[5])
        XCTAssertEqual(thumbnails.map { $0.layoutChildren[1].style.opacity }, [0.35, 0, 0.35, 0.35, 0.35], legacyBehaviors[5])
        XCTAssertEqual(thumbnails.map { $0.layoutChildren[0].style.preventsCapture }, [true, false, false, false, false], legacyBehaviors[4])
        XCTAssertFalse(thumbnails[0].layoutChildren[1].style.preventsCapture, legacyBehaviors[4])
    }

    func testSelectionCentersAndClampsTheStrip() throws {
        let feed = Feed()
        let runtime = try makeRuntime(feed)
        let ids = (0..<12).map { "thumb-\($0)" }
        for (index, offset) in [(0, 0), (4, 16), (5, 60), (11, 168)] {
            feed.send(ids, selected: ids[index], animated: true)
            let scroll = try layout(runtime)
            XCTAssertEqual(scroll.scrollOffset.x, CGFloat(offset), legacyBehaviors[5])
            XCTAssertEqual(cells(scroll).filter { $0.frame.width == 80 }.map(\.style.id), [ids[index]], legacyBehaviors[5])
        }
        let scroll = try layout(runtime)
        scroll.scrollOffset.x = 10
        feed.send(ids, selected: ids[11], animated: true)
        XCTAssertEqual(try layout(runtime).scrollOffset.x, 168, legacyBehaviors[5])
    }

    func testTapsForwardIDsWithoutOptimisticSelection() throws {
        let feed = Feed()
        let runtime = try makeRuntime(feed)
        feed.send(["a", "b", "c"], selected: "a")
        let initial = cells(try layout(runtime))
        let b = try XCTUnwrap(initial.first { $0.style.id == "b" })
        runtime.perform(action: try XCTUnwrap(b.style.onTap), on: b)
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        XCTAssertEqual(feed.calls, [[.string("b")]], legacyBehaviors[6])
        XCTAssertEqual(cells(try layout(runtime)).first?.frame.width, 80, legacyBehaviors[6])

        feed.send(["a", "b", "c"], selected: "b", animated: true)
        XCTAssertEqual(cells(try layout(runtime)).map(\.frame.width), [40, 80, 40], legacyBehaviors[6])
        feed.send(["a", "c"], selected: "c", animated: true)
        XCTAssertEqual(cells(try layout(runtime)).map(\.style.id), ["a", "c"], legacyBehaviors[6])
        XCTAssertEqual(feed.calls, [[.string("b")]], legacyBehaviors[6])
    }

    func testStripIsCentredInTheOverlayAndSizedByItsDocument() throws {
        let feed = Feed()
        let runtime = try makeRuntime(feed)
        feed.send(["a", "b", "c", "d", "e"], selected: "c")
        var scroll = try layout(runtime)
        XCTAssertEqual(try XCTUnwrap(absoluteFrame(of: scroll, in: runtime.root)), CGRect(x: 320, y: 35, width: 260, height: 80), legacyBehaviors[5])

        let many = (0..<30).map { "thumb-\($0)" }
        feed.send(many, selected: many[3])
        scroll = try layout(runtime)
        XCTAssertEqual(try XCTUnwrap(absoluteFrame(of: scroll, in: runtime.root)), CGRect(x: 250, y: 35, width: 400, height: 80), legacyBehaviors[5])
        XCTAssertGreaterThan(scroll.contentSize.width, 400)

        feed.send([])
        scroll = try layout(runtime)
        XCTAssertEqual(try XCTUnwrap(absoluteFrame(of: scroll, in: runtime.root)).width, 0, legacyBehaviors[2])
    }

    func testStripAnimatesItsWidthWithTheUpdate() throws {
        let feed = Feed()
        let runtime = try makeRuntime(feed)
        feed.send(["a", "b", "c"], selected: "a", animated: true)
        let scroll = try layout(runtime)
        let holder = try XCTUnwrap(find(runtime.root) { $0.layoutChildren.contains { $0 === scroll } })
        XCTAssertEqual(holder.style.animation, 0.2, accuracy: 0.001, legacyBehaviors[2])
        feed.send(["a", "b", "c"], selected: "b", animated: false)
        _ = try layout(runtime)
        XCTAssertEqual(holder.style.animation, 0, legacyBehaviors[2])
    }

    private func topmostTappable(_ element: Element, at point: CGPoint, origin: CGPoint = .zero) -> Element? {
        let frame = element.frame.offsetBy(dx: origin.x, dy: origin.y)
        guard frame.contains(point) else { return nil }
        var childOrigin = frame.origin
        if element.kind == .hscroll {
            childOrigin.x -= element.scrollOffset.x
        }
        for child in element.layoutChildren.reversed() {
            if let hit = topmostTappable(child, at: point, origin: childOrigin) { return hit }
        }
        return element.style.onTap == nil ? nil : element
    }

    func testTileTapSelectsInsteadOfDismissing() throws {
        let feed = Feed()
        let runtime = try makeRuntime(feed)
        feed.send(["a", "b", "c", "d", "e"], selected: "c")
        let scroll = try layout(runtime)
        let strip = try XCTUnwrap(absoluteFrame(of: scroll, in: runtime.root))

        let onTile = CGPoint(x: strip.minX + 64, y: strip.midY)
        let tile = try XCTUnwrap(topmostTappable(runtime.root, at: onTile), legacyBehaviors[6])
        XCTAssertEqual(tile.style.id, "b", legacyBehaviors[6])
        runtime.perform(action: try XCTUnwrap(tile.style.onTap), on: tile)
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        XCTAssertEqual(feed.calls, [[.string("b")]], legacyBehaviors[6])
        XCTAssertEqual(feed.controlCalls, [], legacyBehaviors[6])

        let inGap = CGPoint(x: strip.minX + 42, y: strip.midY)
        XCTAssertEqual(topmostTappable(runtime.root, at: inGap)?.style.id, "background", legacyBehaviors[6])
        let aboveStrip = CGPoint(x: strip.midX, y: strip.minY - 10)
        XCTAssertEqual(topmostTappable(runtime.root, at: aboveStrip)?.style.id, "background", legacyBehaviors[6])
    }

    func testTapOnSelectedThumbnailAlsoForwardsSelection() throws {
        let feed = Feed()
        let runtime = try makeRuntime(feed)
        feed.send(["a", "b", "c"], selected: "b")
        let selected = try XCTUnwrap(cells(try layout(runtime)).first { $0.style.id == "b" })
        XCTAssertEqual(selected.frame.width, 80, legacyBehaviors[5])
        runtime.perform(action: try XCTUnwrap(selected.style.onTap), on: selected)
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        XCTAssertEqual(feed.calls, [[.string("b")]], legacyBehaviors[6])
    }
}
