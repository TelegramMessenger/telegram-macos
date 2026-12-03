import Foundation
import LoomCompiler
@testable import LoomCore
import LoomTelegram
import XCTest

final class AudioPlayerBarFlowTests: XCTestCase {
    private enum LegacyBehaviour {
        static let controls = "InlineAudioPlayerView: music exposes previous, next, playlist/repeat mode, track open, close, play, volume and rate alongside the progress bar"
        static let voice = "Voice and video playback omit playlist when canMakeRepeat is false, disable unavailable skip controls and suppress track tap when canOpen is false"
        static let expansion = "Expanding the progress scrub target updates only the progress bar height and y-origin while keeping play, volume and rate controls anchored"
        static let seek = "Dragging the progress bar seeks live, a click seeks on release, and the bar follows the player's progress, buffering and fetching state"
        static let tooltip = "Hovering the expanded progress bar previews the position and shows the time pill below the bar, clamped to the bar's ends"
        static let volume = "Hovering the volume icon opens the volume popover and a click toggles mute"
        static let rate = "A click or right click on the rate icon opens the playback-rate menu"
    }

    private final class Sink: LoomRuntimeDelegate {
        var events: [(name: String, args: [Value])] = []
        func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) { events.append((name, args)) }
        func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) {}
    }

    private final class Bar {
        let runtime: LoomRuntime
        let sink = Sink()

        init() throws {
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let source = try String(contentsOf: root.appendingPathComponent("AudioPlayerUI/Sources/AudioPlayerUI/Loom/audio.playerbar.loom"), encoding: .utf8)
            let libraries = LoomTelegramLibraries.registry()
            let compiled = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
            runtime = LoomRuntime(document: try Document(data: compiled.encoded()), libraries: libraries, trust: .app)
            runtime.delegate = sink
        }

        func layout(width: CGFloat = 524, height: CGFloat = 52) {
            _ = runtime.flush()
            let engine = LayoutEngine(measurer: FixedMeasurer())
            engine.scale = 2
            runtime.root.invalidateSubtreeLayout()
            engine.layout(runtime.root, in: CGSize(width: width, height: height))
        }

        func element(_ id: String) -> Element? { find(id, in: runtime.root) }

        private func find(_ id: String, in root: Element) -> Element? {
            if root.style.id == id { return root }
            return root.children.lazy.compactMap { self.find(id, in: $0) }.first
        }

        func frame(_ id: String) throws -> CGRect { try XCTUnwrap(element(id), id).frameInRoot }

        func texts(in id: String) throws -> [String] {
            var out: [String] = []
            func visit(_ element: Element) {
                if element.kind == .text { out.append(element.style.text) }
                for child in element.children { visit(child) }
            }
            visit(try XCTUnwrap(element(id), id))
            return out
        }

        func tap(_ id: String) throws {
            let target = try XCTUnwrap(element(id), "missing element \(id)")
            let action = try XCTUnwrap(target.style.onTap, "element \(id) has no tap handler")
            runtime.perform(action: action, on: target)
        }

        func menu(_ id: String) throws {
            let target = try XCTUnwrap(element(id), "missing element \(id)")
            let action = try XCTUnwrap(target.style.onMenu, "element \(id) has no menu handler")
            runtime.perform(action: action, on: target)
        }

        func hover(_ id: String, _ hovering: Bool) throws {
            let target = try XCTUnwrap(element(id), "missing element \(id)")
            let action = try XCTUnwrap(target.style.onHover, "element \(id) has no hover handler")
            runtime.perform(action: action, on: target, arguments: [.bool(hovering)])
        }

        func scrub(_ phase: String, _ value: Value = .null) throws {
            let target = try XCTUnwrap(element("progress"))
            let action = try XCTUnwrap(target.style.onScrub)
            runtime.perform(action: action, on: target, arguments: [.string(phase), value])
            _ = runtime.flush()
        }

        func change(_ value: Double) throws {
            let target = try XCTUnwrap(element("progress"))
            let action = try XCTUnwrap(target.style.onChange)
            runtime.perform(action: action, on: target, arguments: [.double(value)])
        }

        func size(width: Double = 500, height: Double = 40, lineY: Double = 38, lineHeight: Double = 2, thickness: Double = 2, expansion: Double = 0) {
            XCTAssertTrue(runtime.handle("size", [.record(LoomRecord([
                "width": .double(width), "height": .double(height), "lineY": .double(lineY), "lineHeight": .double(lineHeight),
                "thickness": .double(thickness), "expansion": .double(expansion),
            ]))]))
        }

        func control(_ id: String, x: Double = 0, w: Double = 16, h: Double = 16, label: String, value: String = "", enabled: Bool = true, hover: Bool = false, menu: Bool = false) -> Value {
            .record(LoomRecord([
                "id": .string(id), "image": .string("playerbar:1:\(id)"), "w": .double(w), "h": .double(h), "x": .double(x),
                "label": .string(label), "value": .string(value), "enabled": .bool(enabled), "hover": .bool(hover), "menu": .bool(menu),
            ]))
        }

        func chrome(title: String = "Night Train", artist: String = "The North Line", canOpen: Bool = true, animated: Bool = false, mode: Double = 18, controls: [Value]? = nil) {
            let defaults: [Value] = [
                control("previous", x: 10, label: "Previous"),
                control("next", x: 70, label: "Next"),
                control("mode", w: 18, h: 18, label: "Playlist"),
                control("close", label: "Close"),
                control("volume", w: 18, h: 18, label: "Volume", hover: true),
                control("rate", w: 28, h: 20, label: "Speed", menu: true),
            ]
            XCTAssertTrue(runtime.handle("chrome", [.record(LoomRecord([
                "title": .string(title), "artist": .string(artist), "animated": .bool(animated), "artistColor": .string("#3d3d3d"),
                "canOpen": .bool(canOpen), "previous": .double(16), "next": .double(16), "dismiss": .double(16), "mode": .double(mode),
                "volume": .double(18), "rate": .double(28), "playLabel": .string("Pause"),
                "fetchTint": .string("#808080@0.4"), "rangeColor": .string("#000000@0.3"), "previewColor": .string("#000000@0.25"),
                "controls": .list(controls ?? defaults),
            ]))]))
        }
    }

    func testControlsEmitTheirEventsAndKeepLegacyOrder() throws {
        let bar = try Bar()
        bar.size()
        bar.chrome()
        bar.layout()

        XCTAssertEqual(try bar.texts(in: "track"), ["Night Train", "The North Line"], LegacyBehaviour.controls)
        for id in ["play", "volume", "rate", "progress", "previous", "next", "mode", "close"] {
            XCTAssertNotNil(bar.element(id), "\(id) \(LegacyBehaviour.controls)")
        }
        XCTAssertEqual(bar.element("play")?.style.accessibilityLabel, "Pause")
        XCTAssertEqual(bar.element("play")?.style.accessibilityRole, "button")
        XCTAssertEqual(bar.element("volume")?.style.accessibilityLabel, "Volume")
        XCTAssertEqual(bar.element("rate")?.style.accessibilityLabel, "Speed")
        let transport = try XCTUnwrap(bar.element("play")?.children.first)
        XCTAssertEqual(transport.kind, .media)
        XCTAssertEqual(transport.style.image, "playerbar:play")
        XCTAssertEqual(transport.style.accessibilityRole, "none")

        for id in ["previous", "next", "mode", "close", "play", "volume", "rate"] { try bar.tap(id) }
        try bar.tap("track")
        XCTAssertEqual(bar.sink.events.map(\.name), Array(repeating: "control", count: 7) + ["message"], LegacyBehaviour.controls)
        XCTAssertEqual(bar.sink.events.prefix(7).map { $0.args.first?.asString ?? "" }, ["previous", "next", "mode", "close", "play", "volume", "rate"], LegacyBehaviour.controls)
    }

    func testVolumeHoverAndRateMenuMatchLegacyTriggers() throws {
        let bar = try Bar()
        bar.size()
        bar.chrome()
        bar.layout()

        try bar.hover("volume", true)
        try bar.hover("volume", false)
        try bar.hover("previous", true)
        XCTAssertEqual(bar.sink.events.map(\.name), ["hover"], LegacyBehaviour.volume)
        XCTAssertEqual(bar.sink.events.first?.args.first?.asString, "volume", LegacyBehaviour.volume)

        bar.sink.events.removeAll()
        try bar.tap("rate")
        try bar.menu("rate")
        XCTAssertEqual(bar.sink.events.map { $0.args.first?.asString ?? "" }, ["rate", "rate"], LegacyBehaviour.rate)
        XCTAssertNil(bar.element("volume")?.style.onMenu, LegacyBehaviour.rate)
        XCTAssertNil(bar.element("previous")?.style.onMenu, LegacyBehaviour.rate)
    }

    func testRightAnchoredControlsKeepLegacyPositions() throws {
        let bar = try Bar()
        bar.size()
        bar.chrome()
        bar.layout()
        let close = try bar.frame("close")
        let volume = try bar.frame("volume")
        let rate = try bar.frame("rate")
        let mode = try bar.frame("mode")
        XCTAssertEqual(close.maxX, 12 + 500 - 12, accuracy: 0.01)
        XCTAssertEqual(volume.minX, 12 + 500 - 22 - 16 - 18, accuracy: 0.01)
        XCTAssertEqual(rate.minX, volume.minX - 10 - 28, accuracy: 0.01)
        XCTAssertEqual(mode.minX, rate.minX - 10 - 18, accuracy: 0.01)
        XCTAssertEqual(volume.minY, 12 + floor((40 - 18) / 2), accuracy: 0.01)
        XCTAssertEqual(rate.minY, 12 + floor((40 - 20) / 2), accuracy: 0.01)
        let play = try bar.frame("play")
        XCTAssertEqual(play.minX, 12 + 15 + 16, accuracy: 0.01)
        XCTAssertEqual(play.minY, 15, accuracy: 0.01)
        XCTAssertEqual(play.width, 34)
        XCTAssertEqual(play.height, 34)
    }

    func testVoiceMessagesOmitPlaylistDisableSkipsAndIgnoreTrackTaps() throws {
        let bar = try Bar()
        bar.size(width: 500)
        bar.chrome(title: "Voice Message", artist: "", canOpen: false, mode: 0, controls: [
            bar.control("previous", x: 10, label: "Previous", enabled: false),
            bar.control("next", x: 70, label: "Next", enabled: false),
            bar.control("close", label: "Close"),
        ])
        bar.layout(height: 66)
        XCTAssertNil(bar.element("mode"), LegacyBehaviour.voice)
        XCTAssertTrue(try XCTUnwrap(bar.element("previous")).style.disabled, LegacyBehaviour.voice)
        XCTAssertTrue(try XCTUnwrap(bar.element("next")).style.disabled, LegacyBehaviour.voice)
        XCTAssertEqual(try XCTUnwrap(bar.element("track")).style.accessibilityRole, "text", LegacyBehaviour.voice)
        try bar.tap("previous")
        try bar.tap("next")
        try bar.tap("track")
        XCTAssertTrue(bar.sink.events.isEmpty, LegacyBehaviour.voice)
        try bar.tap("close")
        XCTAssertEqual(bar.sink.events.count, 1)
    }

    func testExpandingTheProgressBarKeepsControlsStill() throws {
        let bar = try Bar()
        bar.size()
        bar.chrome()
        bar.layout()
        XCTAssertEqual(try bar.frame("progress").height, 2)
        XCTAssertEqual(try bar.frame("progress").minX, 32)
        XCTAssertEqual(try bar.frame("progress").minY, 12 + 38)
        let before = try ["play", "rate", "volume", "close"].map { try bar.frame($0) }

        bar.size(height: 54, lineY: 32, lineHeight: 22, thickness: 6, expansion: 1)
        bar.layout(height: 66)
        let after = try ["play", "rate", "volume", "close"].map { try bar.frame($0) }
        XCTAssertEqual(after, before, LegacyBehaviour.expansion)
        XCTAssertEqual(try bar.frame("progress").height, 22, LegacyBehaviour.expansion)
        XCTAssertEqual(try bar.frame("progress").minY, 12 + 32, LegacyBehaviour.expansion)
        XCTAssertEqual(try bar.frame("progress").width, 460)
    }

    func testProgressBarFollowsPlayerStateBufferingAndFetching() throws {
        let bar = try Bar()
        bar.size()
        bar.chrome()
        bar.layout()
        let slider = try XCTUnwrap(bar.element("progress"))
        XCTAssertEqual(slider.kind, .slider)
        XCTAssertEqual(slider.style.accessibilityRole, "slider", LegacyBehaviour.seek)
        XCTAssertEqual(slider.style.accessibilityValue, "0%", LegacyBehaviour.seek)

        bar.runtime.set("progress", .double(0.4))
        bar.runtime.set("ranges", .list([.list([.double(0.1), .double(0.6)])]))
        bar.runtime.set("clock", .record(["duration": .double(60), "begin": .double(10), "offset": .double(24), "speed": .double(1), "seek": .int(2)]))
        bar.layout()
        XCTAssertEqual(slider.style.value, 0.4, LegacyBehaviour.seek)
        XCTAssertEqual(slider.style.accessibilityValue, "40%", LegacyBehaviour.seek)
        XCTAssertEqual(slider.style.animation, 0.2, "playback updates ease for 0.2 s like the legacy control")
        XCTAssertEqual(slider.style.lineWidth, 2, LegacyBehaviour.seek)
        guard case let .record(linear) = slider.style.linear else { return XCTFail("missing linear options") }
        XCTAssertEqual(linear["align"], "center")
        XCTAssertEqual(linear["round"], true)
        XCTAssertEqual(linear["radius"], 0, "the fill keeps the legacy square end inside the rounded track")
        XCTAssertEqual(linear["ranges"], [[0.1, 0.6]], LegacyBehaviour.seek)
        XCTAssertEqual(linear["fetchingColor"], "#000000@0.3")
        XCTAssertEqual(linear["previewColor"], "#000000@0.25")
        XCTAssertNil(linear["live"], "the bar seeks live like the legacy control")
        guard case let .record(clock) = slider.style.playback else { return XCTFail("a playing song publishes its clock") }
        XCTAssertEqual(clock["duration"]?.asDouble, 60)
        XCTAssertEqual(clock["seek"]?.asDouble, 2)
        XCTAssertEqual(slider.style.tint, .token("text"), LegacyBehaviour.seek)

        bar.runtime.set("animates", .bool(false))
        bar.layout()
        XCTAssertEqual(slider.style.animation, 0, "a seek jumps instead of easing")
        bar.runtime.set("clock", .null)
        bar.runtime.set("fetching", .bool(true))
        bar.layout()
        XCTAssertEqual(slider.style.playback, .null)
        XCTAssertNotEqual(slider.style.tint, .token("text"), LegacyBehaviour.seek)
    }

    func testSeekingAndScrubbingMatchTheLegacyControl() throws {
        let bar = try Bar()
        bar.size(height: 54, lineY: 32, lineHeight: 22, thickness: 6, expansion: 1)
        bar.chrome()
        bar.runtime.set("clock", .record(["duration": .double(60), "begin": .double(10), "offset": .double(24), "speed": .double(1), "seek": .int(2)]))
        bar.layout(height: 66)
        let slider = try XCTUnwrap(bar.element("progress"))
        XCTAssertNotEqual(slider.style.playback, .null)

        try bar.scrub("start")
        bar.layout(height: 66)
        XCTAssertEqual(slider.style.playback, .null, "the playback run pauses while the user drags")
        try bar.change(0.25)
        try bar.change(0.5)
        bar.layout(height: 66)
        XCTAssertEqual(slider.style.value, 0.5, "the fill follows the pointer at once while dragging")
        XCTAssertEqual(bar.sink.events.map(\.name), ["seek", "seek"], LegacyBehaviour.seek)
        XCTAssertEqual(bar.sink.events.compactMap { $0.args.first?.asDouble }, [0.25, 0.5], LegacyBehaviour.seek)
        try bar.scrub("end")
        bar.layout(height: 66)
        XCTAssertNotEqual(slider.style.playback, .null)

        bar.sink.events.removeAll()
        try bar.scrub("hover", .double(0.3))
        try bar.scrub("hover", .null)
        try bar.scrub("move", .double(0.7))
        XCTAssertEqual(bar.sink.events.map(\.name), ["scrub", "scrub"], LegacyBehaviour.tooltip)
        XCTAssertEqual(bar.sink.events.first?.args.first?.asDouble, 0.3)
        XCTAssertEqual(bar.sink.events.last?.args.first, .null)
    }

    func testHoverPreviewAndTooltipPillSitBelowTheBarAndClampToIt() throws {
        let bar = try Bar()
        bar.size(height: 54, lineY: 32, lineHeight: 22, thickness: 6, expansion: 1)
        bar.chrome()
        bar.layout(height: 66)
        XCTAssertNil(bar.element("tooltip"), LegacyBehaviour.tooltip)

        func publish(_ fraction: Double, width: Double = 60) {
            bar.runtime.set("preview", .double(fraction))
            bar.runtime.set("tooltip", .record([
                "spans": .list([.record(["text": .string("1:00  3:20"), "host": .string("time"), "gen": .int(1)])]),
                "width": .double(width), "fraction": .double(fraction), "label": .string("1:00  3:20"),
            ]))
            bar.layout(height: 66)
        }

        publish(0.5)
        let pill = try XCTUnwrap(bar.element("tooltip"), LegacyBehaviour.tooltip)
        XCTAssertTrue(pill.style.hitThrough, LegacyBehaviour.tooltip)
        XCTAssertEqual(pill.style.accessibilityRole, "staticText", LegacyBehaviour.tooltip)
        XCTAssertEqual(pill.style.accessibilityValue, "1:00  3:20", LegacyBehaviour.tooltip)
        XCTAssertEqual(pill.frame.width, 76, LegacyBehaviour.tooltip)
        XCTAssertEqual(pill.frame.height, 24, LegacyBehaviour.tooltip)
        XCTAssertEqual(try bar.frame("tooltip").minX, 12 + 20 + 460 * 0.5 + 12, accuracy: 0.01, LegacyBehaviour.tooltip)
        XCTAssertEqual(try bar.frame("tooltip").minY, 12 + 32 + 11 + 3 + 4, accuracy: 0.01, LegacyBehaviour.tooltip)
        guard case let .record(linear) = try XCTUnwrap(bar.element("progress")).style.linear else { return XCTFail("missing linear options") }
        XCTAssertEqual(linear["preview"], 0.5, LegacyBehaviour.tooltip)

        publish(0)
        XCTAssertEqual(try bar.frame("tooltip").minX, 12 + 20 + 12, accuracy: 0.01, LegacyBehaviour.tooltip)
        publish(1)
        XCTAssertEqual(try bar.frame("tooltip").maxX, 12 + 20 + 460, accuracy: 0.01, LegacyBehaviour.tooltip)

        bar.runtime.set("preview", .null)
        bar.runtime.set("tooltip", .null)
        bar.layout(height: 66)
        XCTAssertNil(bar.element("tooltip"), LegacyBehaviour.tooltip)
    }

    func testTooltipFollowsTheExpandingBar() throws {
        let bar = try Bar()
        bar.size(height: 47, lineY: 23, lineHeight: 14, thickness: 4, expansion: 0.5)
        bar.chrome()
        bar.runtime.set("tooltip", .record([
            "spans": .list([.record(["text": .string("0:10  3:20"), "host": .string("time"), "gen": .int(1)])]),
            "width": .double(50), "fraction": .double(0.2), "label": .string("0:10  3:20"),
        ]))
        bar.layout(height: 59)
        XCTAssertEqual(try bar.frame("tooltip").minY, 12 + 23 + 7 + 2 + 4, accuracy: 0.01, LegacyBehaviour.tooltip)
    }

    func testPlayerBarKeepsThePreviousArtistForAnAnimatedFade() throws {
        var scheduled: [(kind: LoomTimerKind, delay: Double, fire: () -> Void)] = []
        let previousFactory = LoomActionTimers.scheduleFactory
        LoomActionTimers.scheduleFactory = { kind, delay, fire in
            scheduled.append((kind, delay, fire))
            return {}
        }
        defer { LoomActionTimers.scheduleFactory = previousFactory }

        let bar = try Bar()
        bar.size()

        func publish(title: String, artist: String, animated: Bool) {
            bar.chrome(title: title, artist: artist, canOpen: false, animated: animated, mode: 0, controls: [])
            bar.layout()
        }

        publish(title: "Night Train", artist: "The North Line", animated: false)
        let originalTrack = try XCTUnwrap(bar.element("track"))
        XCTAssertEqual(try bar.texts(in: "track"), ["Night Train", "The North Line"])
        let originalWidth = originalTrack.frameInRoot.width
        publish(title: "Voice", artist: "", animated: true)
        XCTAssertEqual(scheduled.count, 1)
        XCTAssertEqual(scheduled.first?.kind, .debounce)
        XCTAssertEqual(scheduled.first?.delay ?? 0, 0.2, accuracy: 0.001)
        let fading = try XCTUnwrap(bar.element("outgoingArtist"))
        XCTAssertEqual(fading.style.text, "The North Line")
        XCTAssertEqual(fading.style.opacity, 0)
        XCTAssertEqual(fading.style.keyframes?.values["opacity"], [1, 0])
        XCTAssertEqual(fading.style.keyframes?.duration, 0.2)
        let titleOnlyTrack = try XCTUnwrap(bar.element("track"))
        XCTAssertEqual(titleOnlyTrack.style.accessibilityLabel, "Voice")
        XCTAssertEqual(try bar.texts(in: "track"), ["Voice"])
        XCTAssertLessThan(titleOnlyTrack.frameInRoot.width, originalWidth)

        publish(title: "Next Track", artist: "The Day Line", animated: true)
        XCTAssertEqual(try bar.texts(in: "track"), ["Next Track", "The Day Line"])
        XCTAssertEqual(bar.element("outgoingArtist")?.style.text, "The North Line")
        try XCTUnwrap(scheduled.first).fire()
        _ = bar.runtime.flush()
        XCTAssertNil(bar.element("outgoingArtist"))
        publish(title: "Plain Track", artist: "", animated: false)
        XCTAssertNil(bar.element("outgoingArtist"))
    }
}
