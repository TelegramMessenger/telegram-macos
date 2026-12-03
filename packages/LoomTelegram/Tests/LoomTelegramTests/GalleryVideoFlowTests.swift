import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class GalleryVideoFlowTests: XCTestCase {
    static let legacyBehaviors = [
        "1. Main controls play/pause icon, enabled state (duration > 0) and VoiceOver labels for playing, paused and buffering(whilePlaying: true/false); tapping calls galleryVideo.playOrPause",
        "2. Current time and duration formatting: --:-- when 0/0, zero-padded mm:ss under an hour, h:mm:ss at or over an hour with a 33 or 40 pt duration box that clips the glyphs without adding an ellipsis",
        "3. Compact layout under 300 pt width: controls width 220, hides volume, fullscreen, options and rewind, moves togglePip to leading 16 and positions the scrubber 16 pt after the measured elapsed-time label",
        "4. Rewind ±15s buttons: hidden under 400 pt viewport or 450 pt controls width or limited controls; enabled and full opacity only when duration > 30 and generationTimestamp != 0; tapping and rewindBackward/rewindForward handlers seek clamped to [0, duration]",
        "5. Limited controls mode (ad videos): height 46, hides play/pause, rewind, volume, fullscreen and options while keeping progress, time labels and PiP",
        "6. Volume toggle (mutes to 0, unmutes to 0.8) and volume slider onChange call galleryVideo.setVolume with VoiceOver mute/unmute labels and percentage value",
        "7. Progress scrubber: linear buffering ranges and playback record, onChange seeks to min(duration, duration * value), onScrub handles hover (live: false), start, move (live: true) and end (live: true/false)",
        "8. Floating scrub preview card: positioned 10 pt above controlsPanel at previewFraction clamped to [10, viewWidth - previewWidth - 10] with image and formatted time badge; hidden in PiP or when controlsHidden",
        "9. Fullscreen, PiP and Close buttons: togglePip calls galleryVideo.togglePip; toggleFullscreen calls toggleFullscreen when !isPip and closePip when isPip, swapping icon and VoiceOver labels",
        "10. Options button: hidden in PiP, compact and limited modes; shows quality icon (auto/hd/sd) when hasQualities else rate image galleryVideo:rate:<rate>; tapping calls showOptions(\"options\")",
        "11. Draggable controls panel: onDrag moves controlsPanel clamped inside [2, viewWidth - controlsWidth - 4] x [2, viewHeight - controlsHeight - 4], commits on ended, and resets on viewport resize or ad visibility change",
        "12. Picture-in-Picture mode (isPipMode): renders pipOverlay with close, expand, volume mute/slider, centered play/pause, bottom progress/time labels, and background onDrag calling galleryVideo.movePipWindow(dx, dy, ended)",
        "13. Auto-hide controls (controlsHidden) hides main controls, PiP overlay and floating preview; buffering indicator (showBuffering) renders centered 40x40 overlay",
        "14. Ad overlay (adVisible): shifts controlsPanel up by adHeight, renders avatar, title, rich spans and Ad pill; tapping card calls galleryVideo.invokeAd; FireTimer + reversed countdown counter transitions to close icon when now >= adDeadline",
        "15. Ad close action: while countdown active and Premium calls disableAds and ui.toast(Chat.DisableAd.Tooltip); while active and non-Premium calls showPremiumNoAds; after countdown calls nextAd",
        "16. Ad pill menu (galleryVideo.showAdMenu anchored to adPill, a dark ContextMenu that pauses the ad countdown while open like legacy FireTimerControl.isPaused): includes Sponsor Info submenu (fixing legacy bug where submenu item was never added to menu), optional Additional Info item, About This Ad, Report Ad, and Remove Ad hidden when premiumIsBlocked; adMenuPick dispatches copyAdInfo+toast, showAdAbout, reportAd and nextAd",
        "17. Library side (SVideoController + GalleryVideoLoomLibrary, not reachable from pure Loom runtime test): HLS/Chunked/Native player lifecycle, release/restore retention, MediaPlaybackControlCenter, ScreenSleepAssertion, Comma/Period 1/30s frame stepping, borderless fullscreen window, idle hide timer, dark options ContextMenu with rate slider and HLS qualities, AdMessagesHistoryContext delays and multi-step reportAdMessage flow",
        "18. Capability trust: compiling gallery.video.loom with .user trust fails because galleryVideo requires .app trust",
    ]

    private static func clock(_ text: String, width: Int = 33) -> Value {
        .record(["width": .int(width), "spans": .list([.record(["text": .string(text)])])])
    }

    private final class Harness {
        var pushData: ((Value) -> Void)?
        var calls: [(String, [Value])] = []
        var menus: [(event: String, items: Value)] = []
        var toasts: [String] = []
        var data: [String: Value] = [
            "status": .string("paused"),
            "bufferingWhilePlaying": .bool(false),
            "showBuffering": .bool(false),
            "timestamp": .double(45),
            "elapsedClock": GalleryVideoFlowTests.clock("00:45"),
            "durationClock": GalleryVideoFlowTests.clock("03:00"),
            "duration": .double(180),
            "generationTimestamp": .double(1),
            "seekId": .int(1),
            "baseRate": .double(1),
            "volume": .double(0.75),
            "volumeIconWidth": .int(22),
            "bufferingRanges": .list([.list([.double(0), .double(0.5)])]),
            "playback": .null,
            "controlsHidden": .bool(false),
            "isControlsLimited": .bool(false),
            "isPip": .bool(false),
            "isPipMode": .bool(false),
            "isFullscreen": .bool(false),
            "rateText": .string("1.0x"),
            "hasQualities": .bool(false),
            "qualityIcon": .string("auto"),
            "optionsWidth": .int(34),
            "optionsHeight": .int(20),
            "previewVisible": .bool(false),
            "previewImage": .string(""),
            "previewWidth": .int(0),
            "previewHeight": .int(0),
            "previewFraction": .double(0),
            "previewTime": .int(0),
            "adVisible": .bool(false),
            "adId": .int(0),
            "adHeight": .int(54),
            "adAvatar": .string(""),
            "adTitle": .string(""),
            "adSpans": .list([]),
            "adDeadline": .double(0),
            "adPausedAt": .null,
            "adClock": .double(0),
            "adMinDuration": .double(15),
            "adSponsorInfo": .string(""),
            "adAdditionalInfo": .string(""),
            "isPremium": .bool(false),
            "premiumIsBlocked": .bool(false),
        ]

        let runtime: LoomRuntime

        init(width: Double = 640, height: Double = 360) throws {
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let file = root.appendingPathComponent("GalleryUI/Sources/GalleryUI/Loom/gallery.video.loom")
            let source = try String(contentsOf: file, encoding: .utf8)

            let libraries = LoomTelegramLibraries.registry()
            var box: Harness?
            libraries.implementSource("galleryVideo.state") { _, _, update in
                box?.pushData = update
                return { box?.pushData = nil }
            }
            libraries.implementAction("galleryVideo.showAdMenu") { args, _ in
                guard args.count >= 3 else { return }
                box?.calls.append(("showAdMenu", args))
                box?.menus.append((args[2].text, args[1]))
            }
            libraries.implementAction("ui.toast") { args, _ in
                box?.toasts.append(args.first?.text ?? "")
            }
            for name in [
                "playOrPause", "seek", "setVolume", "scrubStart", "scrub", "scrubEnd",
                "toggleFullscreen", "togglePip", "closePip", "showOptions",
                "invokeAd", "copyAdInfo", "showAdAbout", "reportAd", "disableAds",
                "showPremiumNoAds", "nextAd", "movePipWindow",
            ] {
                libraries.implementAction("galleryVideo.\(name)") { args, _ in
                    box?.calls.append((name, args))
                }
            }

            let compiled = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
            let document = try Document(data: compiled.encoded())
            XCTAssertEqual(document.meta["background"]?.asString, "clear")
            XCTAssertEqual(document.meta["widthState"]?.asString, "viewWidth")
            XCTAssertEqual(document.meta["heightState"]?.asString, "viewHeight")
            runtime = LoomRuntime(document: document, initialState: ["viewWidth": .double(width), "viewHeight": .double(height)], libraries: libraries, trust: .app)
            box = self
            runtime.activateSources()
            send([:])
        }

        func send(_ values: [String: Value]) {
            for (k, v) in values { data[k] = v }
            pushData?(.record(data))
            _ = runtime.flush()
        }

        func setNow(_ seconds: Double) {
            send(["adClock": .double(seconds)])
        }

        func resize(_ width: Double, _ height: Double) {
            runtime.set("viewWidth", .double(width))
            runtime.set("viewHeight", .double(height))
            _ = runtime.flush()
        }

        func layout() {
            _ = runtime.flush()
            let w = runtime.value(of: "viewWidth")?.asDouble ?? 640
            let h = runtime.value(of: "viewHeight")?.asDouble ?? 360
            LayoutEngine(measurer: FixedMeasurer()).layout(runtime.root, in: CGSize(width: w, height: h))
        }

        func allElements() -> [Element] {
            layout()
            var found: [Element] = []
            func visit(_ e: Element) { found.append(e); e.children.forEach(visit) }
            visit(runtime.root)
            return found
        }

        func element(_ id: String) -> Element? {
            allElements().first { $0.style.id == id }
        }

        func absoluteFrame(_ id: String) throws -> CGRect {
            layout()
            var result: CGRect?
            func visit(_ e: Element, _ origin: CGPoint) {
                let frame = e.frame.offsetBy(dx: origin.x, dy: origin.y)
                if e.style.id == id { result = frame }
                e.layoutChildren.forEach { visit($0, frame.origin) }
            }
            visit(runtime.root, .zero)
            return try XCTUnwrap(result, id)
        }

        func tap(_ id: String) throws {
            let e = try XCTUnwrap(element(id), id)
            runtime.perform(action: try XCTUnwrap(e.style.onTap, id), on: e)
            _ = runtime.flush()
        }

        func change(_ id: String, _ value: Value) throws {
            let e = try XCTUnwrap(element(id), id)
            runtime.perform(action: try XCTUnwrap(e.style.onChange, id), on: e, arguments: [value])
            _ = runtime.flush()
        }

        func scrub(_ id: String, phase: String, value: Double?) throws {
            let e = try XCTUnwrap(element(id), id)
            runtime.perform(action: try XCTUnwrap(e.style.onScrub, id), on: e, arguments: [.string(phase), value.map { .double($0) } ?? .null])
            _ = runtime.flush()
        }

        func drag(_ id: String, dx: Double, dy: Double, ended: Bool) throws {
            let e = try XCTUnwrap(element(id), id)
            runtime.perform(action: try XCTUnwrap(e.style.onDrag, id), on: e, arguments: [.double(dx), .double(dy), .bool(ended), .double(10), .double(10)])
            _ = runtime.flush()
        }
    }

    func testPlayPauseStatesAndFormatting() throws {
        XCTAssertEqual(Self.legacyBehaviors.count, 18)
        let h = try Harness()
        XCTAssertEqual(h.element("playOrPause")?.children.first?.style.image, "icon.videoPlayerPlay", Self.legacyBehaviors[0])
        XCTAssertEqual(h.element("playOrPause")?.style.accessibilityLabel, "VoiceOver.Media.PlaybackPlay", Self.legacyBehaviors[0])
        XCTAssertEqual(h.element("playOrPause")?.style.disabled, false, Self.legacyBehaviors[0])
        XCTAssertEqual(h.element("progress")?.style.accessibilityValue, "00:45 / 03:00", Self.legacyBehaviors[1])
        XCTAssertEqual(try h.absoluteFrame("duration").width, 33, Self.legacyBehaviors[1])

        try h.tap("playOrPause")
        XCTAssertEqual(h.calls.map(\.0), ["playOrPause"], Self.legacyBehaviors[0])

        h.send(["status": .string("playing")])
        XCTAssertEqual(h.element("playOrPause")?.children.first?.style.image, "icon.videoPlayerPause", Self.legacyBehaviors[0])
        XCTAssertEqual(h.element("playOrPause")?.style.accessibilityLabel, "VoiceOver.Media.PlaybackPause", Self.legacyBehaviors[0])

        h.send(["status": .string("buffering"), "bufferingWhilePlaying": .bool(true)])
        XCTAssertEqual(h.element("playOrPause")?.children.first?.style.image, "icon.videoPlayerPause", Self.legacyBehaviors[0])
        h.send(["status": .string("buffering"), "bufferingWhilePlaying": .bool(false)])
        XCTAssertEqual(h.element("playOrPause")?.children.first?.style.image, "icon.videoPlayerPlay", Self.legacyBehaviors[0])

        h.send(["timestamp": .double(0), "duration": .double(0), "elapsedClock": Self.clock("--:--"), "durationClock": Self.clock("--:--")])
        XCTAssertEqual(h.element("progress")?.style.accessibilityValue, "--:-- / --:--", Self.legacyBehaviors[1])
        XCTAssertEqual(h.element("playOrPause")?.style.disabled, true, Self.legacyBehaviors[0])
        XCTAssertEqual(h.element("progress")?.style.disabled, true, Self.legacyBehaviors[0])

        h.send(["timestamp": .double(3723), "duration": .double(7265), "elapsedClock": Self.clock("1:02:03", width: 41), "durationClock": Self.clock("2:01:05", width: 41)])
        XCTAssertEqual(h.element("progress")?.style.accessibilityValue, "1:02:03 / 2:01:05", Self.legacyBehaviors[1])
        XCTAssertEqual(try h.absoluteFrame("duration").width, 40, Self.legacyBehaviors[1])
    }

    func testCompactAndLimitedModes() throws {
        let compact = try Harness(width: 260, height: 300)
        XCTAssertEqual(try compact.absoluteFrame("controlsPanel").width, 220, Self.legacyBehaviors[2])
        XCTAssertNil(compact.element("volumeContainer"), Self.legacyBehaviors[2])
        XCTAssertNil(compact.element("toggleFullscreen"), Self.legacyBehaviors[2])
        XCTAssertNil(compact.element("options"), Self.legacyBehaviors[2])
        XCTAssertNil(compact.element("rewindBackward"), Self.legacyBehaviors[2])
        XCTAssertNotNil(compact.element("togglePip"), Self.legacyBehaviors[2])
        let panelFrame = try compact.absoluteFrame("controlsPanel")
        XCTAssertEqual(try compact.absoluteFrame("togglePip").minX - panelFrame.minX, 16, Self.legacyBehaviors[2])
        XCTAssertEqual(try compact.absoluteFrame("progress").minX - panelFrame.minX, 65, Self.legacyBehaviors[2])
        compact.send(["timestamp": .double(3723), "duration": .double(7265), "elapsedClock": Self.clock("1:02:03", width: 41), "durationClock": Self.clock("2:01:05", width: 41)])
        let elapsed = try compact.absoluteFrame("currentTime")
        let progress = try compact.absoluteFrame("progress")
        XCTAssertEqual(elapsed.width, 41, Self.legacyBehaviors[2])
        XCTAssertEqual(progress.minX - elapsed.maxX, 16, Self.legacyBehaviors[2])
        XCTAssertEqual(progress.width, 75, Self.legacyBehaviors[2])
        XCTAssertEqual(try compact.absoluteFrame("duration").width, 40, Self.legacyBehaviors[1])
        XCTAssertEqual(try compact.absoluteFrame("durationText").width, 41, Self.legacyBehaviors[1])

        let limited = try Harness(width: 640, height: 360)
        limited.send(["isControlsLimited": .bool(true)])
        XCTAssertEqual(try limited.absoluteFrame("controlsPanel").height, 46, Self.legacyBehaviors[4])
        XCTAssertNil(limited.element("playOrPause"), Self.legacyBehaviors[4])
        XCTAssertNil(limited.element("rewindBackward"), Self.legacyBehaviors[4])
        XCTAssertNil(limited.element("volumeContainer"), Self.legacyBehaviors[4])
        XCTAssertNil(limited.element("toggleFullscreen"), Self.legacyBehaviors[4])
        XCTAssertNil(limited.element("options"), Self.legacyBehaviors[4])
        XCTAssertNotNil(limited.element("progress"), Self.legacyBehaviors[4])
        XCTAssertNotNil(limited.element("togglePip"), Self.legacyBehaviors[4])
    }

    func testRewindVisibilityStateAndActions() throws {
        let narrow = try Harness(width: 440, height: 360)
        XCTAssertNil(narrow.element("rewindBackward"), Self.legacyBehaviors[3])
        XCTAssertNil(narrow.element("rewindForward"), Self.legacyBehaviors[3])

        let h = try Harness(width: 640, height: 360)
        XCTAssertEqual(h.element("rewindBackward")?.style.disabled, false, Self.legacyBehaviors[3])
        XCTAssertEqual(h.element("rewindBackward")?.style.opacity, 1, Self.legacyBehaviors[3])
        try h.tap("rewindBackward")
        try h.tap("rewindForward")
        XCTAssertEqual(h.calls.map(\.0), ["seek", "seek"], Self.legacyBehaviors[3])
        XCTAssertEqual(h.calls[0].1, [.double(30)], Self.legacyBehaviors[3])
        XCTAssertEqual(h.calls[1].1, [.double(60)], Self.legacyBehaviors[3])

        h.calls.removeAll()
        h.send(["timestamp": .double(5), "duration": .double(20)])
        XCTAssertEqual(h.element("rewindBackward")?.style.disabled, true, Self.legacyBehaviors[3])
        XCTAssertEqual(h.element("rewindBackward")?.style.opacity, 0.3, Self.legacyBehaviors[3])
        _ = h.runtime.handle("rewindBackward", [])
        _ = h.runtime.handle("rewindForward", [])
        XCTAssertEqual(h.calls.map(\.0), ["seek", "seek"], Self.legacyBehaviors[3])
        XCTAssertEqual(h.calls[0].1.first?.asDouble, 0, Self.legacyBehaviors[3])
        XCTAssertEqual(h.calls[1].1.first?.asDouble, 20, Self.legacyBehaviors[3])
    }

    func testVolumeAndProgressScrubAndPreview() throws {
        let h = try Harness()
        XCTAssertEqual(h.element("volumeToggle")?.style.accessibilityLabel, "VoiceOver.Common.Mute", Self.legacyBehaviors[5])
        XCTAssertEqual(h.element("volumeSlider")?.style.accessibilityValue, "75%", Self.legacyBehaviors[5])
        try h.tap("volumeToggle")
        XCTAssertEqual(h.calls.last?.0, "setVolume", Self.legacyBehaviors[5])
        XCTAssertEqual(h.calls.last?.1.first?.asDouble, 0, Self.legacyBehaviors[5])
        h.send(["volume": .double(0)])
        XCTAssertEqual(h.element("volumeToggle")?.style.accessibilityLabel, "VoiceOver.Common.Unmute", Self.legacyBehaviors[5])
        try h.tap("volumeToggle")
        XCTAssertEqual(h.calls.last?.1.first?.asDouble, 0.8, Self.legacyBehaviors[5])
        try h.change("volumeSlider", .double(0.4))
        XCTAssertEqual(h.calls.last?.1.first?.asDouble, 0.4, Self.legacyBehaviors[5])

        h.calls.removeAll()
        let playback: Value = .record(["duration": .double(180), "begin": .double(10), "offset": .double(45), "speed": .double(1), "seek": .int(1)])
        h.send(["playback": playback])
        XCTAssertEqual(h.element("progress")?.style.playback, playback, Self.legacyBehaviors[6])

        try h.scrub("progress", phase: "hover", value: 0.5)
        try h.scrub("progress", phase: "hover", value: nil)
        try h.scrub("progress", phase: "start", value: nil)
        try h.scrub("progress", phase: "move", value: 0.25)
        try h.scrub("progress", phase: "end", value: nil)
        try h.change("progress", .double(0.25))
        XCTAssertEqual(h.calls.map(\.0), ["scrub", "scrubEnd", "scrubStart", "scrub", "scrubEnd", "seek"], Self.legacyBehaviors[6])
        XCTAssertEqual(h.calls[0].1, [.double(0.5), .bool(false)], Self.legacyBehaviors[6])
        XCTAssertEqual(h.calls[1].1, [.bool(false)], Self.legacyBehaviors[6])
        XCTAssertEqual(h.calls[3].1, [.double(0.25), .bool(true)], Self.legacyBehaviors[6])
        XCTAssertEqual(h.calls[4].1, [.bool(true)], Self.legacyBehaviors[6])
        XCTAssertEqual(h.calls[5].1, [.double(45)], Self.legacyBehaviors[6])

        h.send([
            "previewVisible": .bool(true),
            "previewImage": .string("galleryVideo:preview:1"),
            "previewWidth": .int(150),
            "previewHeight": .int(84),
            "previewFraction": .double(0),
            "previewTime": .int(90),
        ])
        let previewFrame = try h.absoluteFrame("previewCard")
        let panelFrame = try h.absoluteFrame("controlsPanel")
        XCTAssertGreaterThanOrEqual(previewFrame.minX, 10, Self.legacyBehaviors[7])
        XCTAssertEqual(previewFrame.maxY, panelFrame.minY - 10, Self.legacyBehaviors[7])
        XCTAssertEqual(h.element("previewImage")?.style.image, "galleryVideo:preview:1", Self.legacyBehaviors[7])
        XCTAssertEqual(h.element("previewTime")?.style.text, "01:30", Self.legacyBehaviors[7])
    }

    func testLegacyMaterialsUnderPlaybackAndSponsoredOverlays() throws {
        let h = try Harness()
        let darkMaterial: Value = .record(["material": .string("dark")])
        XCTAssertEqual(h.element("controlsPanel")?.style.backdrop, darkMaterial)

        h.send(["adVisible": .bool(true)])
        let ad = try XCTUnwrap(h.element("adCard"))
        XCTAssertEqual(ad.style.backdrop, darkMaterial)
        XCTAssertEqual(ad.style.background, ColorRef(string: "#e4e4e4@0.35"))
    }

    func testFullscreenPipOptionsAndPanelDrag() throws {
        let h = try Harness()
        XCTAssertEqual(h.element("options")?.children.first?.style.image, "galleryVideo:rate:1.0x", Self.legacyBehaviors[9])
        try h.tap("options")
        try h.tap("togglePip")
        try h.tap("toggleFullscreen")
        XCTAssertEqual(h.calls.map(\.0), ["showOptions", "togglePip", "toggleFullscreen"], Self.legacyBehaviors[8])
        XCTAssertEqual(h.calls[0].1, [.string("options")], Self.legacyBehaviors[9])

        h.calls.removeAll()
        h.send(["hasQualities": .bool(true), "qualityIcon": .string("hd"), "isFullscreen": .bool(true)])
        XCTAssertEqual(h.element("options")?.children.first?.style.image, "icon.videoQualityHD", Self.legacyBehaviors[9])
        XCTAssertEqual(h.element("toggleFullscreen")?.style.accessibilityLabel, "VoiceOver.Common.ExitFullscreen", Self.legacyBehaviors[8])

        h.send(["isPip": .bool(true)])
        XCTAssertNil(h.element("options"), Self.legacyBehaviors[9])
        XCTAssertEqual(h.element("toggleFullscreen")?.style.accessibilityLabel, "VoiceOver.Common.Close", Self.legacyBehaviors[8])
        try h.tap("toggleFullscreen")
        XCTAssertEqual(h.calls.map(\.0), ["closePip"], Self.legacyBehaviors[8])

        let start = try h.absoluteFrame("controlsPanel")
        try h.drag("controlsPanel", dx: -500, dy: -500, ended: true)
        let clamped = try h.absoluteFrame("controlsPanel")
        XCTAssertEqual(clamped.minX, 2, Self.legacyBehaviors[10])
        XCTAssertEqual(clamped.minY, 2, Self.legacyBehaviors[10])
        h.resize(700, 400)
        let reset = try h.absoluteFrame("controlsPanel")
        XCTAssertEqual(reset.minX, floor((700 - 510) / 2), Self.legacyBehaviors[10])
        XCTAssertNotEqual(start.origin, clamped.origin, Self.legacyBehaviors[10])
    }

    func testPipModeAutoHideAndBuffering() throws {
        let h = try Harness(width: 260, height: 180)
        h.send(["isPipMode": .bool(true), "showBuffering": .bool(true)])
        XCTAssertNil(h.element("controlsPanel"), Self.legacyBehaviors[11])
        XCTAssertNotNil(h.element("pipOverlay"), Self.legacyBehaviors[11])
        XCTAssertNotNil(h.element("buffering"), Self.legacyBehaviors[12])
        XCTAssertEqual(try h.absoluteFrame("buffering"), CGRect(x: 110, y: 70, width: 40, height: 40), Self.legacyBehaviors[12])

        try h.tap("pipClose")
        try h.tap("pipExpand")
        try h.tap("pipPlayOrPause")
        try h.tap("pipVolumeToggle")
        try h.change("pipVolumeSlider", .double(0.3))
        try h.change("pipProgress", .double(0.5))
        try h.drag("pipDragBackground", dx: 24, dy: -12, ended: true)
        XCTAssertEqual(h.calls.map(\.0), ["closePip", "togglePip", "playOrPause", "setVolume", "setVolume", "seek", "movePipWindow"], Self.legacyBehaviors[11])
        XCTAssertEqual(h.calls[5].1, [.double(90)], Self.legacyBehaviors[11])
        XCTAssertEqual(h.calls[6].1, [.double(24), .double(-12), .bool(true)], Self.legacyBehaviors[11])

        h.send(["controlsHidden": .bool(true)])
        XCTAssertNil(h.element("pipOverlay"), Self.legacyBehaviors[12])
        h.send(["isPipMode": .bool(false)])
        XCTAssertNil(h.element("controlsPanel"), Self.legacyBehaviors[12])
        XCTAssertNil(h.element("previewCard"), Self.legacyBehaviors[12])
    }

    func testSponsorCardUsesMeasuredHeightAndNativeRounding() throws {
        let compact = try Harness(width: 265, height: 480)
        compact.send([
            "adVisible": .bool(true),
            "adHeight": .int(61),
            "adSpans": .list([.record(["text": .string("Sponsored text")])]),
        ])
        XCTAssertEqual(try compact.absoluteFrame("adCard"), CGRect(x: 23, y: 399, width: 220, height: 61))
        XCTAssertEqual(try compact.absoluteFrame("adClose"), CGRect(x: 197, y: 410, width: 40, height: 40))

        let empty = try Harness(width: 490, height: 400)
        empty.send(["adVisible": .bool(true), "adHeight": .int(34)])
        XCTAssertEqual(try empty.absoluteFrame("adCard"), CGRect(x: 5, y: 346, width: 480, height: 34))
        XCTAssertNil(empty.element("adText"))
        XCTAssertEqual(try empty.absoluteFrame("controlsPanel").minY, 248)

        empty.resize(215, 40)
        empty.send(["isPipMode": .bool(true)])
        XCTAssertEqual(try empty.absoluteFrame("adCard"), CGRect(x: 20, y: -14, width: 175, height: 34))
    }

    func testSponsoredCountdownFreezesUntilTheMenuCloses() throws {
        let h = try Harness()
        h.send(["adVisible": .bool(true), "adDeadline": .double(1015), "adMinDuration": .double(15)])
        h.setNow(1000)
        XCTAssertEqual(h.element("adCounter")?.style.text, "14")

        h.setNow(1005.25)
        h.send(["adPausedAt": .double(1005.25)])
        h.setNow(1020)
        XCTAssertEqual(h.element("adCounter")?.style.text, "9")
        XCTAssertEqual(h.element("adFireTimer")?.style.hold, true)
        XCTAssertNil(h.element("adCloseIcon"))

        h.send(["adPausedAt": .null, "adDeadline": .double(1029.75)])
        XCTAssertEqual(h.element("adCounter")?.style.text, "9")
        XCTAssertEqual(h.element("adFireTimer")?.style.hold, false)

        h.setNow(1029.5)
        XCTAssertEqual(h.element("adCounter")?.style.text, "0")
        XCTAssertNil(h.element("adCloseIcon"))
        try h.tap("adClose")
        XCTAssertEqual(h.calls.map(\.0), ["showPremiumNoAds"])

        h.setNow(1029.75)
        XCTAssertNil(h.element("adFireTimer"))
        XCTAssertNotNil(h.element("adCloseIcon"))
        try h.tap("adClose")
        XCTAssertEqual(h.calls.map(\.0), ["showPremiumNoAds", "nextAd"])
    }

    func testAdOverlayCountdownCloseAndMenu() throws {
        let h = try Harness(width: 640, height: 360)
        let baselinePanelY = try h.absoluteFrame("controlsPanel").minY
        h.send([
            "adVisible": .bool(true),
            "adId": .int(1),
            "adHeight": .int(60),
            "adAvatar": .string("peer:305"),
            "adTitle": .string("Sponsored Channel"),
            "adSpans": .list([.record(["text": .string("Try Telegram")])]),
            "adDeadline": .double(1015),
            "adMinDuration": .double(15),
            "adSponsorInfo": .string("Sponsor LLC"),
            "adAdditionalInfo": .string("Extra Info"),
            "isPremium": .bool(false),
            "premiumIsBlocked": .bool(false),
        ])
        h.setNow(1005)
        XCTAssertEqual(try h.absoluteFrame("controlsPanel").minY, baselinePanelY - 60, Self.legacyBehaviors[13])
        XCTAssertEqual(h.element("adAvatar")?.style.image, "peer:305", Self.legacyBehaviors[13])
        XCTAssertEqual(h.element("adTitle")?.style.text, "Sponsored Channel", Self.legacyBehaviors[13])
        XCTAssertEqual(h.element("adCounter")?.style.text, "10", Self.legacyBehaviors[13])
        XCTAssertNotNil(h.element("adFireTimer"), Self.legacyBehaviors[13])
        XCTAssertNil(h.element("adCloseIcon"), Self.legacyBehaviors[13])

        try h.tap("adCard")
        XCTAssertEqual(h.calls.map(\.0), ["invokeAd"], Self.legacyBehaviors[13])

        h.calls.removeAll()
        try h.tap("adClose")
        XCTAssertEqual(h.calls.map(\.0), ["showPremiumNoAds"], Self.legacyBehaviors[14])

        h.calls.removeAll()
        h.send(["isPremium": .bool(true)])
        try h.tap("adClose")
        XCTAssertEqual(h.calls.map(\.0), ["disableAds"], Self.legacyBehaviors[14])
        XCTAssertEqual(h.toasts, ["Chat.DisableAd.Tooltip"], Self.legacyBehaviors[14])

        h.calls.removeAll()
        h.setNow(1016)
        XCTAssertNil(h.element("adFireTimer"), Self.legacyBehaviors[13])
        XCTAssertNotNil(h.element("adCloseIcon"), Self.legacyBehaviors[13])
        try h.tap("adClose")
        XCTAssertEqual(h.calls.map(\.0), ["nextAd"], Self.legacyBehaviors[14])

        func record(_ v: Value) -> LoomRecord? {
            if case let .record(r) = v { return r }
            return nil
        }
        h.calls.removeAll()
        try h.tap("adPill")
        XCTAssertEqual(h.calls.first?.0, "showAdMenu", Self.legacyBehaviors[15])
        XCTAssertEqual(h.calls.first?.1.first, .string("adPill"), Self.legacyBehaviors[15])
        XCTAssertEqual(h.menus.count, 1, Self.legacyBehaviors[15])
        XCTAssertEqual(h.menus[0].event, "adMenuPick", Self.legacyBehaviors[15])
        let menuItems = try XCTUnwrap(h.menus[0].items.asList, Self.legacyBehaviors[15])
        XCTAssertEqual(menuItems.count, 5, Self.legacyBehaviors[15])
        XCTAssertEqual(record(menuItems[0])?["title"]?.text, "Search.Ad.SponsorInfo", Self.legacyBehaviors[15])
        let subItems = try XCTUnwrap(record(menuItems[0])?["items"]?.asList, Self.legacyBehaviors[15])
        XCTAssertEqual(subItems.count, 3, Self.legacyBehaviors[15])
        XCTAssertEqual(record(subItems[0])?["id"]?.text, "sponsorInfo", Self.legacyBehaviors[15])
        XCTAssertEqual(record(subItems[2])?["id"]?.text, "additionalInfo", Self.legacyBehaviors[15])

        h.calls.removeAll()
        h.toasts.removeAll()
        for pick in ["sponsorInfo", "additionalInfo", "about", "report", "remove"] {
            _ = h.runtime.handle("adMenuPick", [.string(pick)])
        }
        XCTAssertEqual(h.calls.map(\.0), ["copyAdInfo", "copyAdInfo", "showAdAbout", "reportAd", "nextAd"], Self.legacyBehaviors[15])
        XCTAssertEqual(h.calls[0].1, [.string("sponsor")], Self.legacyBehaviors[15])
        XCTAssertEqual(h.calls[1].1, [.string("additional")], Self.legacyBehaviors[15])
        XCTAssertEqual(h.toasts, ["Context.Alert.Copied", "Context.Alert.Copied"], Self.legacyBehaviors[15])

        h.menus.removeAll()
        h.send(["adSponsorInfo": .string(""), "premiumIsBlocked": .bool(true)])
        try h.tap("adPill")
        XCTAssertEqual(h.menus[0].items.asList?.count, 2, Self.legacyBehaviors[15])
    }

    func testCapabilitiesRequireAppTrust() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let file = root.appendingPathComponent("GalleryUI/Sources/GalleryUI/Loom/gallery.video.loom")
        let source = try String(contentsOf: file, encoding: .utf8)
        XCTAssertThrowsError(try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .user), Self.legacyBehaviors[17])
    }
}
