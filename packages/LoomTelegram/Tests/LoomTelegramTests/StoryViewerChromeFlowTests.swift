import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

final class StoryViewerChromeFlowTests: XCTestCase {
    private final class Sink: LoomRuntimeDelegate {
        var events: [(name: String, args: [Value])] = []
        func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) { events.append((name, args)) }
        func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) {}
    }

    private func sourceURL() -> URL {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return root.appendingPathComponent("StoriesUI/Sources/StoriesUI/Loom/stories.viewer.chrome.loom")
    }

    private func makeRuntime() throws -> (LoomRuntime, Sink) {
        let source = try String(contentsOf: sourceURL(), encoding: .utf8)
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .app).encoded())
        let sink = Sink()
        let runtime = LoomRuntime(document: document, libraries: LoomTelegramLibraries.registry(), trust: .app)
        runtime.delegate = sink
        runtime.set("width", .int(360))
        runtime.set("height", .int(640))
        return (runtime, sink)
    }

    private func layout(_ runtime: LoomRuntime) {
        _ = runtime.flush()
        let engine = LayoutEngine(measurer: FixedMeasurer())
        engine.scale = 2
        runtime.root.invalidateSubtreeLayout()
        engine.layout(runtime.root, in: CGSize(width: 360, height: 640))
    }

    private func element(_ id: String, in runtime: LoomRuntime) -> Element? {
        _ = runtime.flush()
        var found: Element?
        runtime.root.forEachDescendant { if $0.style.id == id { found = $0 } }
        return found
    }

    private func frame(_ id: String, in runtime: LoomRuntime, file: StaticString = #filePath, line: UInt = #line) throws -> CGRect {
        layout(runtime)
        return try XCTUnwrap(element(id, in: runtime), id, file: file, line: line).frameInRoot
    }

    private func bar(_ count: Int, selected: Int, seekable: Bool = false, value: Double = 0) -> Value {
        .record([
            "count": .int(count),
            "selected": .int(selected),
            "seekable": .bool(seekable),
            "value": .double(value),
        ])
    }

    private func rect(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ extra: [String: Value] = [:]) -> Value {
        var fields: [String: Value] = ["x": .double(x), "y": .double(y), "w": .double(w), "h": .double(h)]
        for (key, value) in extra { fields[key] = value }
        return .record(fields)
    }

    private func spans(_ key: String) -> Value {
        .list([.record(["text": .string(key), "host": .string(key), "gen": .int(1)])])
    }

    private func head(animated: Bool = false, ring: String = "", repost: Bool = false, byline: Bool = false, live: Bool = false, press: Bool = false, swallow: Bool = false, privacy: Bool = true, more: Bool = true, muted: Bool = true) -> Value {
        var head: [String: Value] = [
            "visible": .bool(true),
            "animated": .bool(animated),
            "avatar": .string("peer:1"),
            "ring": .string(ring),
        ]
        head["author"] = rect(12, 16, 232, 32, ["label": .string("Alice"), "value": .string("5 minutes ago"), "dateLabel": .string("Bob")])
        head["title"] = .record(["x": .double(42), "y": .double(0), "spans": spans("title")])
        head["date"] = rect(42, 19, 80, 13, ["on": .bool(true), "press": .bool(press), "swallow": .bool(swallow), "tx": .double(0), "ty": .double(0), "spans": spans("date")])
        head["live"] = rect(0, 1, 30, 11, ["on": .bool(live)])
        head["repost"] = rect(0, 0, 27, 16, ["on": .bool(repost), "iconX": .double(0), "iconY": .double(2), "iconW": .double(12), "iconH": .double(12), "avatar": .string("peer:2"), "avatarX": .double(15), "avatarY": .double(2)])
        head["byline"] = rect(0, 0, 60, 16, ["on": .bool(byline), "avatar": .string("peer:3"), "avatarX": .double(0), "avatarY": .double(2), "nameX": .double(15), "nameY": .double(1), "spans": spans("name")])
        head["more"] = rect(331, 20, 24, 24, ["on": .bool(more), "label": .string("More")])
        head["privacy"] = rect(302, 20, 24, 24, ["on": .bool(privacy), "image": .string("storyChrome:privacy.closeFriends"), "label": .string("Story Privacy"), "value": .string("Close Friends")])
        head["muted"] = rect(273, 20, 24, 24, ["on": .bool(muted)])
        return .record(head)
    }

    func testProgressSegmentsFollowTheLegacyListViewGeometry() throws {
        let (runtime, _) = try makeRuntime()
        runtime.set("bar", bar(5, selected: 2))
        let partSize = (360.0 - 12 - 4 * 2) / 5
        for index in 0..<5 {
            let segment = try frame("segment\(index)", in: runtime)
            XCTAssertEqual(segment.minX, 6 + Double(index) * (partSize + 2), accuracy: 0.001)
            XCTAssertEqual(segment.minY, 6)
            XCTAssertEqual(segment.width, partSize, accuracy: 0.001)
            XCTAssertEqual(segment.height, 2)
            XCTAssertEqual(try XCTUnwrap(element("segment\(index)", in: runtime)).style.opacity, index < 2 ? 1 : 0.3, accuracy: 0.001)
        }
        XCTAssertNil(element("segment5", in: runtime))
    }

    func testManyStoriesKeepTwoPointSegmentsLikeLegacy() throws {
        let (runtime, _) = try makeRuntime()
        runtime.set("bar", bar(120, selected: 0))
        let last = try frame("segment119", in: runtime)
        XCTAssertEqual(last.width, 2)
        XCTAssertEqual(last.minX, 6 + 119 * 4)
    }

    func testSeekBarSitsOnTheSelectedSegmentAndRunsThePlaybackClock() throws {
        let (runtime, sink) = try makeRuntime()
        runtime.set("bar", bar(4, selected: 1, seekable: true, value: 0.25))
        let clock: Value = .record([
            "duration": .double(8),
            "begin": .double(100),
            "offset": .double(2),
            "speed": .double(1),
            "seek": .int(3),
        ])
        runtime.set("clock", clock)
        let seek = try frame("seek", in: runtime)
        let partSize = (360.0 - 12 - 3 * 2) / 4
        XCTAssertEqual(seek.minX, 6 + (partSize + 2), accuracy: 0.001)
        XCTAssertEqual(seek.minY, 2)
        XCTAssertEqual(seek.width, partSize, accuracy: 0.001)
        XCTAssertEqual(seek.height, 10)
        let element = try XCTUnwrap(self.element("seek", in: runtime))
        XCTAssertEqual(element.style.playback, clock)

        let scrub = try XCTUnwrap(element.style.onScrub)
        runtime.perform(action: scrub, on: element, arguments: [.string("start"), .null])
        runtime.perform(action: scrub, on: element, arguments: [.string("move"), .double(0.4)])
        runtime.perform(action: scrub, on: element, arguments: [.string("move"), .null])
        runtime.perform(action: scrub, on: element, arguments: [.string("end"), .null])
        runtime.perform(action: try XCTUnwrap(element.style.onChange), on: element, arguments: [.double(0.6)])
        XCTAssertEqual(sink.events.map(\.name), ["seekStart", "seek", "seekFinish", "seek"])
        XCTAssertEqual(sink.events[1].args, [.double(0.4)])
        XCTAssertEqual(sink.events[3].args, [.double(0.6)])
    }

    func testPhotoStoriesShowTheFillWithoutSeeking() throws {
        let (runtime, sink) = try makeRuntime()
        runtime.set("bar", bar(3, selected: 0, seekable: false, value: 0))
        let element = try XCTUnwrap(self.element("seek", in: runtime))
        XCTAssertNil(element.style.onScrub)
        XCTAssertNil(element.style.onChange)
        XCTAssertTrue(element.style.hitThrough)
        XCTAssertTrue(sink.events.isEmpty)

        let hold = try XCTUnwrap(self.element("seekHold", in: runtime))
        runtime.perform(action: try XCTUnwrap(hold.style.onPress), on: hold, arguments: [.bool(true), .double(1), .double(1)])
        runtime.perform(action: try XCTUnwrap(hold.style.onPress), on: hold, arguments: [.bool(false), .double(1), .double(1)])
        XCTAssertEqual(sink.events.map(\.name), ["seekStart", "seekFinish"])
        XCTAssertEqual(try frame("seekHold", in: runtime), try frame("seek", in: runtime))
    }

    func testTheProgressStripSwallowsTapsAcrossTheWholeWidthLikeTheLegacyNavigator() throws {
        let (runtime, sink) = try makeRuntime()
        runtime.set("bar", bar(3, selected: 1))
        XCTAssertEqual(try frame("progressStrip", in: runtime), CGRect(x: 0, y: 2, width: 360, height: 10))
        let strip = try XCTUnwrap(element("progressStrip", in: runtime))
        runtime.perform(action: try XCTUnwrap(strip.style.onTap), on: strip)
        XCTAssertEqual(sink.events.map(\.name), ["noop"])
    }

    func testControlsHidingFadesTheProgressBarOverTheLegacyDuration() throws {
        let (runtime, _) = try makeRuntime()
        runtime.set("bar", bar(3, selected: 0))
        XCTAssertEqual(element("progress", in: runtime)?.style.opacity, 1)
        runtime.set("ui", .record(["hidden": .bool(true), "animated": .bool(true)]))
        let progress = try XCTUnwrap(element("progress", in: runtime))
        XCTAssertEqual(progress.style.opacity, 0)
        XCTAssertEqual(progress.style.animation, 0.2)
        runtime.set("ui", .record(["hidden": .bool(false), "animated": .bool(false)]))
        XCTAssertEqual(element("progress", in: runtime)?.style.animation, 0)
    }

    func testSideShadesExistOnlyWithNeighboursAndLightUpOnPress() throws {
        let (runtime, _) = try makeRuntime()
        XCTAssertNil(element("prevShade", in: runtime))
        XCTAssertNil(element("nextShade", in: runtime))
        runtime.set("shade", .record(["hasPrev": .bool(true), "hasNext": .bool(true), "prev": .bool(false), "next": .bool(false), "animated": .bool(true)]))
        XCTAssertEqual(element("prevShade", in: runtime)?.style.opacity, 0)
        XCTAssertEqual(element("nextShade", in: runtime)?.style.opacity, 0)
        runtime.set("shade", .record(["hasPrev": .bool(true), "hasNext": .bool(true), "prev": .bool(true), "next": .bool(false), "animated": .bool(true)]))
        XCTAssertEqual(element("prevShade", in: runtime)?.style.opacity, 1)
        XCTAssertEqual(element("nextShade", in: runtime)?.style.opacity, 0)
        XCTAssertEqual(element("prevShade", in: runtime)?.style.animation, 0.2)
        let prev = try frame("prevShade", in: runtime)
        let next = try frame("nextShade", in: runtime)
        XCTAssertEqual(prev, CGRect(x: 0, y: 0, width: 40, height: 640))
        XCTAssertEqual(next, CGRect(x: 320, y: 0, width: 40, height: 640))
        XCTAssertTrue(try XCTUnwrap(element("prevShade", in: runtime)).style.hitThrough)
    }

    func testPauseOverlayDimsTheStoryAndClosesTheInputOnTap() throws {
        let (runtime, sink) = try makeRuntime()
        XCTAssertNil(element("pauseOverlay", in: runtime))
        runtime.set("pause", .record(["shown": .bool(true), "label": .string("Close"), "animated": .bool(true)]))
        XCTAssertEqual(try frame("pauseOverlay", in: runtime), CGRect(x: 0, y: 0, width: 360, height: 640))
        let overlay = try XCTUnwrap(element("pauseOverlay", in: runtime))
        runtime.perform(action: try XCTUnwrap(overlay.style.onTap), on: overlay)
        XCTAssertEqual(sink.events.map(\.name), ["pauseOverlay"])
        runtime.set("pause", .record(["shown": .bool(false), "label": .string("Close"), "animated": .bool(true)]))
        XCTAssertNil(element("pauseOverlay", in: runtime))
    }

    func testHeaderPlacesTheLegacyControlsAndKeepsDecorationClickThrough() throws {
        let (runtime, _) = try makeRuntime()
        XCTAssertNil(element("header", in: runtime))
        runtime.set("head", head())
        runtime.set("mute", .record(["image": .string("storyChrome:muted"), "label": .string("Unmute")]))

        XCTAssertEqual(try frame("authorButton", in: runtime), CGRect(x: 12, y: 16, width: 232, height: 32))
        XCTAssertEqual(try frame("avatar", in: runtime), CGRect(x: 12, y: 16, width: 32, height: 32))
        XCTAssertEqual(try frame("more", in: runtime), CGRect(x: 331, y: 20, width: 24, height: 24))
        XCTAssertEqual(try frame("privacy", in: runtime), CGRect(x: 302, y: 20, width: 24, height: 24))
        XCTAssertEqual(try frame("mute", in: runtime), CGRect(x: 273, y: 20, width: 24, height: 24))
        XCTAssertEqual(try frame("date", in: runtime), CGRect(x: 54, y: 35, width: 80, height: 13))
        XCTAssertEqual(try frame("headerShadow", in: runtime), CGRect(x: 0, y: 0, width: 360, height: 74))
        XCTAssertTrue(try XCTUnwrap(element("headerShadow", in: runtime)).style.hitThrough)
        XCTAssertNil(element("ring", in: runtime))
        XCTAssertNil(element("repost", in: runtime))
        XCTAssertNil(element("byline", in: runtime))
        XCTAssertNil(element("liveBadge", in: runtime))
        XCTAssertNil(try XCTUnwrap(element("date", in: runtime)).style.onTap)
    }

    func testHeaderHidesAbsentButtonsAndShowsLiveAndRepostParts() throws {
        let (runtime, _) = try makeRuntime()
        runtime.set("head", head(ring: "#FF3777", repost: true, byline: true, live: true, press: true, privacy: false, more: false, muted: false))
        XCTAssertNil(element("more", in: runtime))
        XCTAssertNil(element("privacy", in: runtime))
        XCTAssertNil(element("mute", in: runtime))
        XCTAssertEqual(try frame("ring", in: runtime), CGRect(x: 10, y: 14, width: 36, height: 36))
        XCTAssertNotNil(element("repost", in: runtime))
        XCTAssertNotNil(element("byline", in: runtime))
        XCTAssertNotNil(element("liveBadge", in: runtime))
        XCTAssertNotNil(try XCTUnwrap(element("date", in: runtime)).style.onTap)
    }

    func testHeaderActionsReachTheHostLikeTheLegacyControls() throws {
        let (runtime, sink) = try makeRuntime()
        runtime.set("head", head(press: true))
        runtime.set("mute", .record(["image": .string("storyChrome:muted"), "label": .string("Unmute")]))
        func tap(_ id: String) throws {
            let element = try XCTUnwrap(self.element(id, in: runtime), id)
            runtime.perform(action: try XCTUnwrap(element.style.onTap, id), on: element)
        }
        func menu(_ id: String) throws {
            let element = try XCTUnwrap(self.element(id, in: runtime), id)
            runtime.perform(action: try XCTUnwrap(element.style.onMenu, id), on: element)
        }
        try tap("authorButton")
        try tap("date")
        try tap("mute")
        try tap("privacy")
        try tap("more")
        XCTAssertEqual(sink.events.map(\.name), ["author", "date", "mute", "privacy", "more"])

        sink.events.removeAll()
        let mute = try XCTUnwrap(element("mute", in: runtime))
        runtime.perform(action: try XCTUnwrap(mute.style.onLongPress), on: mute)
        try menu("mute")
        let more = try XCTUnwrap(element("more", in: runtime))
        runtime.perform(action: try XCTUnwrap(more.style.onLongPress), on: more)
        try menu("more")
        try menu("privacy")
        try menu("authorButton")
        try menu("date")
        XCTAssertEqual(sink.events.map(\.name), ["volume", "volume", "more", "more", "rightDown", "rightDown", "rightDown"])
    }

    func testHeldAuthorAndUnknownForwardRowsSwallowTheTapLikeLegacy() throws {
        let (runtime, sink) = try makeRuntime()
        runtime.set("head", head(repost: true, swallow: true))
        let author = try XCTUnwrap(element("authorButton", in: runtime))
        runtime.perform(action: try XCTUnwrap(author.style.onLongPress), on: author)
        let date = try XCTUnwrap(element("date", in: runtime))
        runtime.perform(action: try XCTUnwrap(date.style.onTap), on: date)
        XCTAssertEqual(sink.events.map(\.name), ["noop", "noop"])
    }

    func testHeaderFadesWithTheControlsWhileHolding() throws {
        let (runtime, _) = try makeRuntime()
        runtime.set("head", head())
        XCTAssertEqual(element("header", in: runtime)?.style.opacity, 1)
        runtime.set("ui", .record(["hidden": .bool(true), "animated": .bool(true)]))
        let header = try XCTUnwrap(element("header", in: runtime))
        XCTAssertEqual(header.style.opacity, 0)
        XCTAssertEqual(header.style.animation, 0.2)
    }

    func testHeaderAccessibilityExposesTitleDateAndPrivacyValue() throws {
        let (runtime, _) = try makeRuntime()
        runtime.set("head", head())
        runtime.set("mute", .record(["image": .string("storyChrome:muted"), "label": .string("Unmute")]))
        let author = try XCTUnwrap(element("authorButton", in: runtime))
        XCTAssertEqual(author.style.accessibilityLabel, "Alice")
        XCTAssertEqual(author.style.accessibilityValue, .string("5 minutes ago"))
        XCTAssertEqual(element("privacy", in: runtime)?.style.accessibilityValue, .string("Close Friends"))
        XCTAssertEqual(element("privacy", in: runtime)?.style.accessibilityLabel, "Story Privacy")
        XCTAssertEqual(element("mute", in: runtime)?.style.accessibilityLabel, "Unmute")
        XCTAssertEqual(element("more", in: runtime)?.style.accessibilityLabel, "More")
    }

    private func reactionItem(index: Int = 0, sticker: String = "storyChrome:layer.reaction.0.b", counter: String = "", count: Int = 0, flip: Double = 1) -> Value {
        .record([
            "kind": .string("reaction"), "index": .int(index), "id": .string("area\(index)"),
            "x": .double(100), "y": .double(200), "w": .double(70), "h": .double(70), "rotation": .double(15), "flip": .double(flip),
            "cover": .string("storyChrome:areaCover.light"), "bx": .double(-3.5), "by": .double(-5.6), "bw": .double(77), "bh": .double(76),
            "sticker": .string(sticker), "sx": .double(10), "sy": .double(12), "ss": .double(45), "stickerScale": .double(count > 0 ? 0.8 : 1),
            "counter": .string(counter), "count": .int(count),
        ])
    }

    private func weatherItem(index: Int = 1, sticker: String = "") -> Value {
        .record([
            "kind": .string("weather"), "index": .int(index), "id": .string("area\(index)"),
            "x": .double(20), "y": .double(300), "w": .double(120), "h": .double(40), "rotation": .double(-8),
            "color": .string("#FFCC00"), "radius": .double(6.8), "tx": .double(60), "ty": .double(10), "spans": spans("weather"),
            "emoji": .string("☀️"), "ex": .double(10), "ey": .double(5), "es": .double(28), "efont": .double(25), "sticker": .string(sticker),
        ])
    }

    func testMusicBadgeDrawsTheLegacyPillAndOpensItsMenuOnTap() throws {
        let (runtime, sink) = try makeRuntime()
        XCTAssertNil(element("music", in: runtime))
        runtime.set("music", .record([
            "on": .bool(true), "x": .double(12), "y": .double(500), "w": .double(150), "h": .double(24), "label": .string("Song, Artist"),
            "iconX": .double(8), "iconY": .double(5), "iconW": .double(14), "iconH": .double(14),
            "titleX": .double(26), "titleY": .double(4), "titleSpans": spans("music.title"),
            "artist": .bool(true), "dotX": .double(80), "dotY": .double(4), "dotSpans": spans("music.dot"),
            "artistX": .double(90), "artistY": .double(4), "artistSpans": spans("music.artist"),
        ]))
        XCTAssertEqual(try frame("music", in: runtime), CGRect(x: 12, y: 500, width: 150, height: 24))
        let badge = try XCTUnwrap(element("music", in: runtime))
        XCTAssertEqual(badge.style.accessibilityLabel, "Song, Artist")
        runtime.perform(action: try XCTUnwrap(badge.style.onTap), on: badge)
        runtime.perform(action: try XCTUnwrap(badge.style.onLongPress), on: badge)
        XCTAssertEqual(sink.events.map(\.name), ["music", "noop"])
    }

    func testReactionAreaTapsEmitTheAreaIndexAndKeepTheCounterHostedOverTheCover() throws {
        let (runtime, sink) = try makeRuntime()
        runtime.set("areas", .record(["animated": .bool(false), "items": .list([reactionItem(counter: "storyChrome:counter.0", count: 12, flip: -1)])]))
        XCTAssertEqual(try frame("area0", in: runtime), CGRect(x: 100, y: 200, width: 70, height: 70))
        let area = try XCTUnwrap(element("area0", in: runtime))
        XCTAssertFalse(area.style.hitThrough)
        runtime.perform(action: try XCTUnwrap(area.style.onTap), on: area)
        XCTAssertEqual(sink.events.map(\.name), ["area"])
        XCTAssertEqual(sink.events[0].args, [.int(0)])
    }

    func testWeatherAreaNeverTakesTheClickAndDrawsTheLegacyFill() throws {
        let (runtime, sink) = try makeRuntime()
        runtime.set("areas", .record(["animated": .bool(false), "items": .list([reactionItem(), weatherItem()])]))
        XCTAssertEqual(try frame("area1", in: runtime), CGRect(x: 20, y: 300, width: 120, height: 40))
        let weather = try XCTUnwrap(element("area1", in: runtime))
        XCTAssertTrue(weather.style.hitThrough)
        XCTAssertNil(weather.style.onTap)
        XCTAssertTrue(sink.events.isEmpty)
        runtime.set("areas", .record(["animated": .bool(false), "items": .list([reactionItem()])]))
        XCTAssertNil(element("area1", in: runtime))
    }

    private func captionRecord(revealed: Bool = false, height: Double = 100, repost: Bool = false, tall: Bool = true) -> Value {
        var fields: [String: Value] = [
            "on": .bool(true), "revealed": .bool(revealed), "animated": .bool(true),
            "h": .double(height), "y": .double(640 - height), "shade": .string(revealed ? "#000000E6" : "#00000000"),
            "media": .string("storyChrome:caption"),
        ]
        if repost {
            let h = tall ? 36.0 : 20.0
            fields["repost"] = .record([
                "on": .bool(true), "y": .double(640 - height - h - (revealed ? 10 : 0)), "w": .double(113), "h": .double(h), "radius": .double(tall ? 5 : 10),
                "border": .bool(tall), "dash": .string("storyChrome:layer.repost.dash"), "icon": .string("storyChrome:layer.repost.icon"),
                "ix": .double(6), "iy": .double(2), "iw": .double(14), "ih": .double(14),
                "nameSpans": spans("repost.name"), "textOn": .bool(tall), "textSpans": spans("repost.text"), "textX": .double(8), "textY": .double(h - 19),
                "label": .string("Channel"),
            ])
        } else {
            fields["repost"] = .record(["on": .bool(false)])
        }
        return .record(fields)
    }

    func testCaptionBlockSitsAtTheBottomWithTheLegacyShadow() throws {
        let (runtime, sink) = try makeRuntime()
        XCTAssertNil(element("caption", in: runtime))
        runtime.set("cap", captionRecord())
        XCTAssertEqual(try frame("captionShadow", in: runtime), CGRect(x: 0, y: 540, width: 360, height: 100))
        XCTAssertEqual(try frame("captionBackground", in: runtime), CGRect(x: 0, y: 540, width: 360, height: 100))
        XCTAssertEqual(try frame("captionText", in: runtime), CGRect(x: 0, y: 540, width: 360, height: 100))
        XCTAssertTrue(try XCTUnwrap(element("captionShadow", in: runtime)).style.hitThrough)
        XCTAssertNil(element("captionDismiss", in: runtime))
        XCTAssertTrue(sink.events.isEmpty)
    }

    func testRevealedCaptionDimsTheBlockAndAnyTapOutsideTheTextConceals() throws {
        let (runtime, sink) = try makeRuntime()
        runtime.set("cap", captionRecord(revealed: true, height: 228))
        XCTAssertEqual(try frame("captionDismiss", in: runtime), CGRect(x: 0, y: 0, width: 360, height: 640))
        let dismiss = try XCTUnwrap(element("captionDismiss", in: runtime))
        runtime.perform(action: try XCTUnwrap(dismiss.style.onTap), on: dismiss)
        XCTAssertEqual(sink.events.map(\.name), ["captionToggle"])
        XCTAssertEqual(element("captionBackground", in: runtime)?.style.animation, 0.2)
    }

    func testCaptionFadesWithTheControlsWhileHoldingOrTyping() throws {
        let (runtime, _) = try makeRuntime()
        runtime.set("cap", captionRecord())
        XCTAssertEqual(element("caption", in: runtime)?.style.opacity, 1)
        runtime.set("capui", .record(["hidden": .bool(true), "animated": .bool(true)]))
        let caption = try XCTUnwrap(element("caption", in: runtime))
        XCTAssertEqual(caption.style.opacity, 0)
        XCTAssertEqual(caption.style.animation, 0.2)
    }

    func testRepostPillStacksAboveTheCaptionAndOpensTheForwardedStory() throws {
        let (runtime, sink) = try makeRuntime()
        runtime.set("cap", captionRecord(repost: true))
        XCTAssertEqual(try frame("captionRepost", in: runtime), CGRect(x: 10, y: 504, width: 113, height: 36))
        let pill = try XCTUnwrap(element("captionRepost", in: runtime))
        XCTAssertEqual(pill.style.accessibilityLabel, "Channel")
        runtime.perform(action: try XCTUnwrap(pill.style.onTap), on: pill)
        runtime.perform(action: try XCTUnwrap(pill.style.onLongPress), on: pill)
        XCTAssertEqual(sink.events.map(\.name), ["repost", "noop"])

        runtime.set("cap", captionRecord(revealed: true, height: 228, repost: true, tall: false))
        XCTAssertEqual(try frame("captionRepost", in: runtime), CGRect(x: 10, y: 640 - 228 - 20 - 10, width: 113, height: 20))
    }
}
