import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

// Legacy behaviour (S-287, GalleryModernControls.swift):
// - updatePeer/updateInterface: the author's avatar (60 pt at x 80, centred, opacity 0.7, 1 while hovered) and name (medium 18, #999999, white while hovered, cut to 30 characters)
// - updateInterface: the date (14, #999999, white while hovered) 2 pt under the middle and the name 2 pt above it; no date (timestamp 0) centres the name
// - GalleryModernControls.update: nothing happens for entries without interfaceState; the timestamp is reduced by timeDifference (library side, GalleryControlsLoomLibrary.update, not asserted here)
// - GalleryModernControls.update: share is shown from entry.canShare && interactions.canShare() once the author has loaded (the formula is library side; the file's use of canShare is asserted)
// - updatePeer: name cut with prefixWithDots(30), deleted-user fallback only without a peer (library side)
// - updateControlsVisible: the entry classification (ad, image, video with HLS, graphic, other file, playable webpage, photo with video, direct media) is GalleryControlsLoomLibrary.entryFacts (library side); the matrix it feeds is asserted here
// - updateControlsVisible: the per-entry button matrix, sticky for branches that set nothing (instant media that is neither photo nor video, unplayable webpages, direct media that is neither photo nor video keeps rotate)
// - updateControlsVisible: an ad hides zoom, rotate, fast save, share and more
// - GalleryModernControls.update: zoom out is enabled while magnify > min, zoom in while magnify < max (the comparison is library side; the enabled flags are asserted)
// - layout: more at width - 140, share left of it, fast save left of share (or more), rotate 60 pt further left, zoom in left of rotate (or 120 pt left of share/more), zoom out left of zoom in
// - button handlers: share, more (menus anchored to the button), rotate left, zoom in, zoom out, fast save
// - mouseUp: avatar or name opens the author (only with a peer), the date opens the message, anywhere else outside the strip dismisses
// - Legacy bug not copied: GalleryPageController's leftMouseUp handler dismissed the gallery for any click whose hit view was GalleryModernControlsView, so clicks on the name and date text (drawn by that view) closed the gallery before mouseUp ran; here they open the author and the message as mouseUp intended
// - Legacy bug not copied: once an ad entry was shown, More stayed hidden for every later item and share came back on the ad when its author loaded; here share and more are hidden only while the current entry is an ad
// - GalleryPageController live-photo hold: a mouse down over the overlay (buttons included) never starts the 0.3 s hold (GalleryViewer hands the pager the overlay view; app side, not reachable from this test)
// - accessibilityChildren: the close element (24 pt at the leading edge, centred), the author element labelled with the title, the date element labelled with the date; the buttons' VoiceOver labels
// - viewDidLoad: the thumbnail strip (S-251) is drawn in the overlay document, centred, 35 pt from the top
// - animateIn: fades in while moving up from below the window, the strip with it; animateOut: fades out; no hover before animateIn (updateVisibility needs frame.minY >= 0)

final class GalleryControlsFlowTests: XCTestCase {
    private let legacyBehaviors = [
        "Author avatar, name and hover",
        "Name and date placement",
        "Share follows canShare once the author loads",
        "Button visibility matrix, sticky where legacy sets nothing",
        "An ad hides every button",
        "Zoom limits",
        "Button positions",
        "Button actions",
        "Clicks on the author, the date and the empty overlay",
        "VoiceOver elements",
        "Thumbnail strip host",
        "Appearance phases",
    ]

    private final class Feed {
        var update: ((Value) -> Void)?
        var calls: [(String, [Value])] = []
        var data: [String: Value] = [
            "phase": .string("in"),
            "entry": .record(["kind": .string("image"), "noSave": .bool(false), "photoVideo": .bool(false)]),
            "canShare": .bool(true),
            "hasPeer": .bool(true),
            "avatar": .string("peer:287"),
            "name": .string("Gallery Author"),
            "author": .string("Gallery Author"),
            "date": .string("Today at 10:00"),
            "zoomIn": .bool(true),
            "zoomOut": .bool(true),
        ]

        func send(_ values: [String: Value]) {
            for (key, value) in values { data[key] = value }
            update?(.record(data))
        }

        func entry(_ kind: String, noSave: Bool = false, photoVideo: Bool = false) {
            send(["entry": .record(["kind": .string(kind), "noSave": .bool(noSave), "photoVideo": .bool(photoVideo)])])
        }
    }

    private func makeRuntime(_ feed: Feed) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let file = root.appendingPathComponent("GalleryUI/Sources/GalleryUI/Loom/gallery.controls.loom")
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("galleryControls.state") { args, _, update in
            XCTAssertEqual(args, [])
            feed.update = update
            return { feed.update = nil }
        }
        for name in ["openInfo", "openMessage", "share", "more", "zoomIn", "zoomOut", "rotate", "fastSave", "dismiss", "close"] {
            libraries.implementAction("galleryControls.\(name)") { args, _ in feed.calls.append((name, args)) }
        }
        libraries.implementSource("galleryThumbs.state") { _, _, update in
            update(.record(["items": .list([]), "selected": .string(""), "revision": .int(0), "animated": .bool(false)]))
            return {}
        }
        libraries.implementAction("galleryThumbs.select") { _, _ in }
        let source = try String(contentsOf: file, encoding: .utf8)
        XCTAssertThrowsError(try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .user))
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.meta["background"]?.asString, "clear")
        let runtime = LoomRuntime(document: document, libraries: libraries, trust: .app)
        runtime.activateSources()
        feed.send([:])
        return runtime
    }

    private func layout(_ runtime: LoomRuntime) {
        _ = runtime.flush()
        LayoutEngine(measurer: FixedMeasurer()).layout(runtime.root, in: CGSize(width: 900, height: 150))
    }

    private func all(_ runtime: LoomRuntime) -> [Element] {
        var found: [Element] = []
        func visit(_ e: Element) { found.append(e); e.children.forEach(visit) }
        visit(runtime.root)
        return found
    }

    private func element(_ id: String, _ runtime: LoomRuntime) -> Element? {
        layout(runtime)
        return all(runtime).first { $0.style.id == id }
    }

    private func absoluteFrame(_ id: String, _ runtime: LoomRuntime) throws -> CGRect {
        layout(runtime)
        var result: CGRect?
        func visit(_ e: Element, _ origin: CGPoint) {
            let frame = e.frame.offsetBy(dx: origin.x, dy: origin.y)
            if e.style.id == id { result = frame }
            e.layoutChildren.forEach { visit($0, frame.origin) }
        }
        visit(runtime.root, .zero)
        return try XCTUnwrap(result, id)
    }

    private func visible(_ runtime: LoomRuntime) -> Set<String> {
        layout(runtime)
        return Set(all(runtime).map(\.style.id).filter { ["zoomIn", "zoomOut", "rotate", "fastSave", "share", "more"].contains($0) })
    }

    private func tap(_ id: String, _ runtime: LoomRuntime) throws {
        let e = try XCTUnwrap(element(id, runtime), id)
        runtime.perform(action: try XCTUnwrap(e.style.onTap, id), on: e)
        _ = runtime.flush()
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
    }

    private func hover(_ id: String, _ hovering: Bool, _ runtime: LoomRuntime) throws {
        let e = try XCTUnwrap(element(id, runtime), id)
        runtime.perform(action: try XCTUnwrap(e.style.onHover, id), on: e, arguments: [.bool(hovering)])
        _ = runtime.flush()
    }

    func testAuthorAvatarNameAndHover() throws {
        let feed = Feed()
        let runtime = try makeRuntime(feed)
        let gray = ColorRef(string: "#999999")
        let white = ColorRef(string: "#ffffff")
        XCTAssertEqual(element("photo", runtime)?.style.image, "peer:287", legacyBehaviors[0])
        XCTAssertEqual(try absoluteFrame("photo", runtime), CGRect(x: 80, y: 45, width: 60, height: 60), legacyBehaviors[0])
        XCTAssertEqual(element("photo", runtime)?.style.opacity, 0.7, legacyBehaviors[0])
        XCTAssertEqual(element("name", runtime)?.style.text, "Gallery Author", legacyBehaviors[0])
        XCTAssertEqual(element("name", runtime)?.style.font.size, 18, legacyBehaviors[0])
        XCTAssertEqual(element("name", runtime)?.style.foreground, gray, legacyBehaviors[0])
        XCTAssertEqual(element("date", runtime)?.style.foreground, gray, legacyBehaviors[0])

        try hover("name", true, runtime)
        XCTAssertEqual(element("name", runtime)?.style.foreground, white, legacyBehaviors[0])
        XCTAssertEqual(element("date", runtime)?.style.foreground, gray, legacyBehaviors[0])
        try hover("name", false, runtime)
        try hover("date", true, runtime)
        XCTAssertEqual(element("date", runtime)?.style.foreground, white, legacyBehaviors[0])
        XCTAssertEqual(element("name", runtime)?.style.foreground, gray, legacyBehaviors[0])
        try hover("date", false, runtime)
        try hover("photo", true, runtime)
        XCTAssertEqual(element("photo", runtime)?.style.opacity, 1, legacyBehaviors[0])
        try hover("photo", false, runtime)
        XCTAssertEqual(element("photo", runtime)?.style.opacity, 0.7, legacyBehaviors[0])
    }

    func testNameAndDatePlacement() throws {
        let feed = Feed()
        let runtime = try makeRuntime(feed)
        let name = try absoluteFrame("name", runtime)
        let date = try absoluteFrame("date", runtime)
        XCTAssertEqual(name.minX, 150, legacyBehaviors[1])
        XCTAssertEqual(name.maxY, 73, legacyBehaviors[1])
        XCTAssertEqual(date.minX, 150, legacyBehaviors[1])
        XCTAssertEqual(date.minY, 77, legacyBehaviors[1])
        XCTAssertEqual(element("date", runtime)?.style.font.size, 14, legacyBehaviors[1])

        feed.send(["date": .string("")])
        XCTAssertNil(element("date", runtime), legacyBehaviors[1])
        let centred = try absoluteFrame("name", runtime)
        XCTAssertEqual(centred.minX, 150, legacyBehaviors[1])
        XCTAssertEqual(centred.midY, 75, legacyBehaviors[1])
    }

    func testShareFollowsCanShare() throws {
        let feed = Feed()
        let runtime = try makeRuntime(feed)
        XCTAssertTrue(visible(runtime).contains("share"), legacyBehaviors[2])
        feed.send(["canShare": .bool(false)])
        XCTAssertFalse(visible(runtime).contains("share"), legacyBehaviors[2])
        feed.entry("video")
        XCTAssertFalse(visible(runtime).contains("share"), legacyBehaviors[2])
        feed.send(["canShare": .bool(true)])
        XCTAssertTrue(visible(runtime).contains("share"), legacyBehaviors[2])
    }

    func testButtonVisibilityMatrix() throws {
        let feed = Feed()
        let runtime = try makeRuntime(feed)
        let all: Set<String> = ["zoomIn", "zoomOut", "rotate", "fastSave", "share", "more"]
        XCTAssertEqual(visible(runtime), all, legacyBehaviors[3])

        feed.entry("image", noSave: true)
        XCTAssertEqual(visible(runtime), all.subtracting(["fastSave"]), legacyBehaviors[3])
        feed.entry("keep")
        XCTAssertEqual(visible(runtime), all.subtracting(["fastSave"]), legacyBehaviors[3])
        feed.entry("graphic")
        XCTAssertEqual(visible(runtime), all, legacyBehaviors[3])
        feed.entry("video", noSave: true)
        XCTAssertEqual(visible(runtime), all.subtracting(["fastSave"]), legacyBehaviors[3])
        feed.entry("file")
        XCTAssertEqual(visible(runtime), all.subtracting(["rotate"]), legacyBehaviors[3])
        feed.entry("file", noSave: true)
        XCTAssertEqual(visible(runtime), all.subtracting(["rotate", "fastSave"]), legacyBehaviors[3])
        feed.entry("webVideo")
        XCTAssertEqual(visible(runtime), all.subtracting(["rotate", "fastSave"]), legacyBehaviors[3])
        feed.entry("none")
        XCTAssertEqual(visible(runtime), ["share", "more"], legacyBehaviors[3])
        feed.entry("keep")
        XCTAssertEqual(visible(runtime), ["share", "more"], legacyBehaviors[3])
        feed.entry("photo", photoVideo: true)
        XCTAssertEqual(visible(runtime), all.subtracting(["rotate"]), legacyBehaviors[3])
        feed.entry("photo")
        XCTAssertEqual(visible(runtime), all, legacyBehaviors[3])
        feed.entry("mediaRotate")
        XCTAssertEqual(visible(runtime), all.subtracting(["fastSave"]), legacyBehaviors[3])
        feed.entry("file")
        feed.entry("media")
        XCTAssertEqual(visible(runtime), all.subtracting(["rotate", "fastSave"]), legacyBehaviors[3])
        feed.entry("all")
        XCTAssertEqual(visible(runtime), all, legacyBehaviors[3])
        feed.entry("media")
        XCTAssertEqual(visible(runtime), all.subtracting(["fastSave"]), legacyBehaviors[3])
    }

    func testAdHidesEveryButton() throws {
        let feed = Feed()
        let runtime = try makeRuntime(feed)
        feed.entry("ad")
        XCTAssertEqual(visible(runtime), [], legacyBehaviors[4])
        feed.send(["canShare": .bool(true)])
        XCTAssertEqual(visible(runtime), [], legacyBehaviors[4])
        feed.entry("keep")
        XCTAssertEqual(visible(runtime), ["share", "more"], legacyBehaviors[4])
        feed.entry("image")
        XCTAssertEqual(visible(runtime), ["zoomIn", "zoomOut", "rotate", "fastSave", "share", "more"], legacyBehaviors[4])
    }

    func testZoomLimits() throws {
        let feed = Feed()
        let runtime = try makeRuntime(feed)
        XCTAssertEqual(element("zoomIn", runtime)?.style.disabled, false, legacyBehaviors[5])
        XCTAssertEqual(element("zoomOut", runtime)?.style.disabled, false, legacyBehaviors[5])
        feed.send(["zoomOut": .bool(false)])
        XCTAssertEqual(element("zoomOut", runtime)?.style.disabled, true, legacyBehaviors[5])
        XCTAssertEqual(element("zoomIn", runtime)?.style.disabled, false, legacyBehaviors[5])
        feed.send(["zoomOut": .bool(true), "zoomIn": .bool(false)])
        XCTAssertEqual(element("zoomIn", runtime)?.style.disabled, true, legacyBehaviors[5])
        XCTAssertEqual(element("zoomOut", runtime)?.style.disabled, false, legacyBehaviors[5])
    }

    func testButtonPositions() throws {
        let feed = Feed()
        let runtime = try makeRuntime(feed)
        func xs() throws -> [String: CGFloat] {
            var result: [String: CGFloat] = [:]
            for id in visible(runtime) {
                let frame = try absoluteFrame(id, runtime)
                XCTAssertEqual(frame.size, CGSize(width: 60, height: 60), legacyBehaviors[6])
                XCTAssertEqual(frame.minY, 45, legacyBehaviors[6])
                result[id] = frame.minX
            }
            return result
        }
        XCTAssertEqual(try xs(), ["more": 760, "share": 700, "fastSave": 640, "rotate": 520, "zoomIn": 460, "zoomOut": 400], legacyBehaviors[6])
        feed.send(["canShare": .bool(false)])
        XCTAssertEqual(try xs(), ["more": 760, "fastSave": 700, "rotate": 580, "zoomIn": 520, "zoomOut": 460], legacyBehaviors[6])
        feed.entry("image", noSave: true)
        XCTAssertEqual(try xs(), ["more": 760, "rotate": 640, "zoomIn": 580, "zoomOut": 520], legacyBehaviors[6])
        feed.entry("file")
        XCTAssertEqual(try xs(), ["more": 760, "fastSave": 700, "zoomIn": 640, "zoomOut": 580], legacyBehaviors[6])
        feed.entry("webVideo")
        feed.send(["canShare": .bool(true)])
        XCTAssertEqual(try xs(), ["more": 760, "share": 700, "zoomIn": 580, "zoomOut": 520], legacyBehaviors[6])
    }

    func testButtonActions() throws {
        let feed = Feed()
        let runtime = try makeRuntime(feed)
        for id in ["share", "more", "zoomIn", "zoomOut", "rotate", "fastSave"] {
            try tap(id, runtime)
        }
        XCTAssertEqual(feed.calls.map(\.0), ["share", "more", "zoomIn", "zoomOut", "rotate", "fastSave"], legacyBehaviors[7])
        XCTAssertEqual(feed.calls[0].1, [.string("share")], legacyBehaviors[7])
        XCTAssertEqual(feed.calls[1].1, [.string("more")], legacyBehaviors[7])
        XCTAssertEqual(element("share", runtime)?.style.onTap != nil, true, legacyBehaviors[7])
    }

    func testClicksOnAuthorDateAndEmptyOverlay() throws {
        let feed = Feed()
        let runtime = try makeRuntime(feed)
        feed.send(["hasPeer": .bool(false)])
        try tap("photo", runtime)
        try tap("name", runtime)
        XCTAssertTrue(feed.calls.isEmpty, legacyBehaviors[8])
        feed.send(["hasPeer": .bool(true)])
        try tap("photo", runtime)
        try tap("name", runtime)
        try tap("date", runtime)
        try tap("background", runtime)
        XCTAssertEqual(feed.calls.map(\.0), ["openInfo", "openInfo", "openMessage", "dismiss"], legacyBehaviors[8])
        XCTAssertEqual(try absoluteFrame("background", runtime), CGRect(x: 0, y: 0, width: 900, height: 150), legacyBehaviors[8])
    }

    func testVoiceOverElements() throws {
        let feed = Feed()
        let runtime = try makeRuntime(feed)
        XCTAssertEqual(try absoluteFrame("close", runtime), CGRect(x: 0, y: 63, width: 24, height: 24), legacyBehaviors[9])
        XCTAssertEqual(element("close", runtime)?.style.accessibilityLabel, "VoiceOver.Common.Close", legacyBehaviors[9])
        try tap("close", runtime)
        XCTAssertEqual(feed.calls.map(\.0), ["close"], legacyBehaviors[9])
        XCTAssertEqual(element("photo", runtime)?.style.accessibilityLabel, "Gallery Author", legacyBehaviors[9])
        XCTAssertEqual(element("date", runtime)?.style.accessibilityLabel, "Today at 10:00", legacyBehaviors[9])
        let labels = ["share": "Share", "more": "More", "zoomIn": "ZoomIn", "zoomOut": "ZoomOut", "rotate": "Rotate", "fastSave": "Save"]
        for (id, key) in labels {
            XCTAssertEqual(element(id, runtime)?.style.accessibilityLabel, "VoiceOver.Common.\(key)", legacyBehaviors[9])
        }
    }

    func testThumbnailStripHost() throws {
        let feed = Feed()
        let runtime = try makeRuntime(feed)
        XCTAssertEqual(try absoluteFrame("thumbs", runtime), CGRect(x: 450, y: 35, width: 0, height: 80), legacyBehaviors[10])
    }

    func testAppearancePhases() throws {
        let feed = Feed()
        feed.data["phase"] = .string("hidden")
        let runtime = try makeRuntime(feed)
        layout(runtime)
        XCTAssertEqual(runtime.root.style.offsetY, 150, legacyBehaviors[11])
        XCTAssertEqual(runtime.root.style.opacity, 0, legacyBehaviors[11])
        XCTAssertGreaterThan(runtime.root.style.animation, 0, legacyBehaviors[11])
        try hover("name", true, runtime)
        XCTAssertEqual(element("name", runtime)?.style.foreground, ColorRef(string: "#999999"), legacyBehaviors[11])
        feed.send(["phase": .string("in")])
        layout(runtime)
        XCTAssertEqual(runtime.root.style.offsetY, 0, legacyBehaviors[11])
        XCTAssertEqual(runtime.root.style.opacity, 1, legacyBehaviors[11])
        XCTAssertEqual(element("name", runtime)?.style.foreground, ColorRef(string: "#ffffff"), legacyBehaviors[11])
        XCTAssertEqual(element("photo", runtime)?.style.opacity, 0.7, legacyBehaviors[11])
        feed.send(["phase": .string("out")])
        layout(runtime)
        XCTAssertEqual(runtime.root.style.offsetY, 0, legacyBehaviors[11])
        XCTAssertEqual(runtime.root.style.opacity, 0, legacyBehaviors[11])
    }
}
