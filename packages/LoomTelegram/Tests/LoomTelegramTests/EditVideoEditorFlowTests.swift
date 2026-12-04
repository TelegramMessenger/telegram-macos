import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class EditVideoEditorFlowTests: XCTestCase {
    private let legacyBehaviors = [
        "The crop, paint and tools buttons open their steps and turn accent once the step has edits; the quality button opens the quality menu and is dimmed and inactive for a muted GIF.",
        "The mute button shows only for a video with sound and toggles sending as a GIF.",
        "Done hands the result over once when something changed, and behaves as Cancel otherwise.",
        "Cancel or Esc closes at once without changes and asks to discard otherwise; a confirmed discard reports the cancellation.",
        "The trim timeline draws the thumbnail strip, the dimmed outside of the trim, the trim frame with its grips and the playhead; a press seeks, a handle drag trims, Left and Right step by a quarter of a second once the timeline was clicked."
    ]

    private final class Calls {
        var actions: [String] = []
        var update: ((Value) -> Void)?
        var trimUpdate: ((Value) -> Void)?
    }

    private func trimRecord(frame: Bool = true, moving: Bool = false, count: Int = 4, collapsed: Bool = false) -> Value {
        let playhead: Value = .record([
            "x": .double(moving ? 388 : 11), "y": .double(0), "h": .double(48), "hidden": .bool(collapsed),
            "moving": .bool(moving), "hold": .double(0), "from": .double(11), "duration": .double(moving ? 6 : 0), "run": .int(moving ? 1 : 0),
        ])
        let thumbs: Value = .record(["count": .int(count), "width": .double(71), "generation": .int(3)])
        let fields: [String: Value] = [
            "w": .double(400), "h": .double(48), "stripY": .double(4), "stripH": .double(40),
            "thumbs": thumbs, "frame": .bool(frame), "frameX": .double(0), "frameW": .double(400),
            "framePath": .string("M9 0 H391 C395.972 0 400 4.028 400 9 V31 C400 35.972 395.972 40 391 40 H9 C4.028 40 0 35.972 0 31 V9 C0 4.028 4.028 0 9 0 Z"),
            "color": .string("#ffffff"), "curtainLeftW": .double(11), "curtainRightX": .double(389), "curtainRightW": .double(11),
            "gripLeftX": .double(4.5), "gripRightX": .double(393.5), "gripY": .double(14),
            "handleLeftX": .double(-6), "handleRightX": .double(382), "handleW": .double(24),
            "playhead": playhead, "collapsed": .bool(collapsed), "enabled": .bool(true), "canTrim": .bool(frame && !collapsed),
            "value": .double(0),
        ]
        return .record(fields)
    }

    private func runtime(_ state: [String: Value] = [:]) throws -> (LoomRuntime, Calls) {
        var packages = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { packages.deleteLastPathComponent() }
        let file = packages.appendingPathComponent("ImageCanvasUI/Sources/ImageCanvasUI/Loom/media.video_editor.loom")
        let source = try String(contentsOf: file, encoding: .utf8)
        let calls = Calls()
        let libraries = LoomTelegramLibraries.registry()
        var editor: [String: Value] = ["muted": false, "hasAudio": true, "degrees": 0, "mirrored": false, "hasCropRect": false,
                                      "paintingCount": 0, "entityCount": 0, "toolValues": .list([]), "bestQuality": 5,
                                      "levels": .list([["id": 5, "resolution": 1080]])]
        for (key, value) in state { editor[key] = value }
        let initial = Value.record(editor.mapValues { $0 })
        libraries.implementSource("videoEditor.state") { _, _, update in
            calls.update = update
            update(initial)
            return {}
        }
        libraries.implementSource("videoTrim.state") { _, _, update in
            calls.trimUpdate = update
            update(self.trimRecord())
            return {}
        }
        for name in ["pointer", "key", "select"] {
            libraries.implementAction("videoTrim." + name) { args, _ in calls.actions.append("trim." + name + " " + args.map { $0.text }.joined(separator: " ")) }
        }
        libraries.implementAction("ui.pass") { _, _ in calls.actions.append("pass") }
        for name in ["mute", "quality", "crop", "paint", "tools", "finish", "cancelled"] {
            libraries.implementAction("videoEditor." + name) { args, _ in calls.actions.append(name + (args.isEmpty ? "" : " " + args[0].text)) }
        }
        libraries.implementAction("ui.done") { _, _ in calls.actions.append("done") }
        libraries.implementAction("ui.confirm") { args, _ in calls.actions.append("confirm " + args[0].text) }
        libraries.implementAction("ui.menu") { args, _ in calls.actions.append("menu " + args[0].text) }
        let compiled = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
        let document = try Document(data: compiled.encoded())
        let runtime = LoomRuntime(document: document, initialState: [:], lazy: false, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return (runtime, calls)
    }

    private func element(_ runtime: LoomRuntime, _ id: String) -> Element? {
        var found: Element?
        runtime.root.forEachDescendant { if $0.style.id == id { found = $0 } }
        return found
    }

    private func image(_ runtime: LoomRuntime, _ id: String) -> String? {
        guard let element = element(runtime, id) else { return nil }
        if !element.style.image.isEmpty { return element.style.image }
        var found: String?
        element.forEachDescendant { if found == nil, !$0.style.image.isEmpty { found = $0.style.image } }
        return found
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let element = try XCTUnwrap(element(runtime, id), id)
        runtime.perform(action: try XCTUnwrap(element.style.onTap, id), on: element)
        _ = runtime.flush()
    }

    func testSteps() throws {
        let (runtime, calls) = try runtime(["hasCropRect": true])
        XCTAssertEqual(runtime.document.meta["backdrop"]?.asString, "blur")
        XCTAssertEqual(image(runtime, "crop"), "canvas:videoEditor:crop:on")
        XCTAssertEqual(image(runtime, "paint"), "canvas:videoEditor:paint")
        try tap(runtime, "crop")
        try tap(runtime, "paint")
        try tap(runtime, "tools")
        try tap(runtime, "quality")
        XCTAssertEqual(calls.actions, ["crop", "paint", "tools", "menu qualityPicked"])
        XCTAssertTrue(runtime.handle("qualityPicked", ["2"]))
        _ = runtime.flush()
        XCTAssertEqual(calls.actions.last, "quality 2")
    }

    func testMute() throws {
        let (runtime, calls) = try runtime()
        try tap(runtime, "mute")
        XCTAssertEqual(calls.actions, ["mute"])
        let (silent, _) = try self.runtime(["hasAudio": false])
        XCTAssertNil(element(silent, "mute"))
    }

    func testGifDisablesQuality() throws {
        let (runtime, calls) = try runtime(["muted": true])
        XCTAssertEqual(image(runtime, "mute"), "canvas:videoEditor:gif")
        XCTAssertTrue(runtime.handle("quality", []))
        _ = runtime.flush()
        XCTAssertFalse(calls.actions.contains("menu qualityPicked"))
    }

    func testDoneWithChangesOnce() throws {
        let (runtime, calls) = try runtime(["trimmed": true])
        try tap(runtime, "done")
        try tap(runtime, "done")
        XCTAssertEqual(calls.actions, ["finish", "done"])
    }

    func testDoneWithoutChangesCancels() throws {
        let (runtime, calls) = try runtime()
        try tap(runtime, "done")
        XCTAssertEqual(calls.actions, ["cancelled", "done"])
    }

    func testCancelWithChangesConfirms() throws {
        let (runtime, calls) = try runtime(["trimmed": true])
        XCTAssertTrue(runtime.handle("close", []))
        _ = runtime.flush()
        XCTAssertEqual(calls.actions, ["confirm discard"])
        XCTAssertTrue(runtime.handle("discard", []))
        _ = runtime.flush()
        XCTAssertEqual(calls.actions, ["confirm discard", "cancelled", "done"])
    }

    func testScrubberDrawsTimeline() throws {
        let (runtime, _) = try runtime()
        XCTAssertNotNil(element(runtime, "scrubber"))
        XCTAssertNotNil(element(runtime, "scrubber.frame"))
        XCTAssertNotNil(element(runtime, "scrubber.curtainLeft"))
        XCTAssertNotNil(element(runtime, "scrubber.curtainRight"))
        XCTAssertNil(try XCTUnwrap(element(runtime, "scrubber.playhead")).style.keyframes)
        var images: [String] = []
        runtime.root.forEachDescendant { if $0.style.image.hasPrefix("videoTrim:") { images.append($0.style.image) } }
        XCTAssertEqual(images.sorted(), ["videoTrim:scrubber:3:0", "videoTrim:scrubber:3:1", "videoTrim:scrubber:3:2", "videoTrim:scrubber:3:3"])
    }

    func testScrubberPlayheadRunsWithKeyframes() throws {
        let (runtime, calls) = try runtime()
        calls.trimUpdate?(trimRecord(moving: true))
        _ = runtime.flush()
        let playhead = try XCTUnwrap(element(runtime, "scrubber.playhead"))
        XCTAssertNotNil(playhead.style.keyframes)
        calls.trimUpdate?(trimRecord())
        _ = runtime.flush()
        XCTAssertNil(try XCTUnwrap(element(runtime, "scrubber.playhead")).style.keyframes)
    }

    func testScrubberWithoutTrimDrawsNoFrame() throws {
        let (runtime, calls) = try runtime()
        calls.trimUpdate?(trimRecord(frame: false, count: 0))
        _ = runtime.flush()
        XCTAssertNil(element(runtime, "scrubber.frame"))
        XCTAssertNil(element(runtime, "scrubber.curtainLeft"))
        XCTAssertNotNil(element(runtime, "scrubber.playhead"))
        var images = 0
        runtime.root.forEachDescendant { if $0.style.image.hasPrefix("videoTrim:") { images += 1 } }
        XCTAssertEqual(images, 0)
    }

    func testCollapsedScrubberHidesPlayheadAndPressActivates() throws {
        let (runtime, calls) = try runtime()
        calls.trimUpdate?(trimRecord(collapsed: true))
        _ = runtime.flush()
        XCTAssertNil(element(runtime, "scrubber.playhead"))
        XCTAssertTrue(runtime.handle("trimSelect", [.string("scrubber")]))
        _ = runtime.flush()
        XCTAssertEqual(calls.actions, ["trim.select scrubber"])
    }

    func testScrubberPointerEventsReachTheTimeline() throws {
        let (runtime, calls) = try runtime()
        XCTAssertTrue(runtime.handle("trimPointer", [.string("scrubber"), .string("press"), .double(120)]))
        XCTAssertTrue(runtime.handle("trimPointer", [.string("scrubber"), .string("drag"), .double(14)]))
        XCTAssertTrue(runtime.handle("trimPointer", [.string("scrubber"), .string("release"), .double(134)]))
        _ = runtime.flush()
        XCTAssertEqual(calls.actions, ["trim.pointer scrubber press 120", "trim.pointer scrubber drag 14", "trim.pointer scrubber release 134"])
    }

    func testArrowKeysStepTheClickedTimeline() throws {
        let (runtime, calls) = try runtime()
        XCTAssertTrue(runtime.handle("key", [.string("left")]))
        _ = runtime.flush()
        XCTAssertEqual(calls.actions, ["pass"])
        XCTAssertTrue(runtime.handle("trimPointer", [.string("scrubber"), .string("press"), .double(120)]))
        XCTAssertTrue(runtime.handle("key", [.string("right")]))
        XCTAssertTrue(runtime.handle("key", [.string("down")]))
        _ = runtime.flush()
        XCTAssertEqual(calls.actions, ["pass", "trim.pointer scrubber press 120", "trim.key scrubber right", "pass"])
    }

    func testVoiceOverAdjustReachesTheTimeline() throws {
        let (runtime, calls) = try runtime()
        XCTAssertTrue(runtime.handle("trimKey", [.string("scrubber"), .string("left")]))
        _ = runtime.flush()
        XCTAssertEqual(calls.actions, ["trim.key scrubber left"])
    }
}
