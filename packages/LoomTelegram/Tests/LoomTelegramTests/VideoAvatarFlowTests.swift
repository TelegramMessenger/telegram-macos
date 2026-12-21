import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

final class VideoAvatarFlowTests: XCTestCase {
    static let legacyBehaviors = [
        "Prepare an oriented local clip, reject invalid media with an error, and preserve the caller's export quality.",
        "Open with a centered square crop and play from zero, within a maximum ten-second selection. Playhead updates follow playback and the clip loops from the left trim.",
        "Regenerate progressive thumbnails after changing the crop. Move and resize the square within the video, honor the minimum crop size, and reset it on a double click.",
        "Drag either trim handle with one- and ten-second length limits. Drag the selected range as a unit. Pause and seek while trimming, then resume from the start.",
        "Click or use the labeled accessibility control to select a cover, or press and hold to pause and scrub before selecting on release. A selection outside the new trim clears the cover.",
        "Generate a high- and low-resolution cover. Flash the cover over the crop, shrink it to the marker, and resume on success or generation failure. Clicking the cover jumps to its frame.",
        "Set and Return request export with crop, trim and cover. Invalid input does not close the editor. The caller can wait for a generated thumbnail, approve, or dismiss its confirmation and retry.",
        "Approval closes once and forwards the export signal. Cancel closes, stops preview work and delivers no export. Escape and outside click do not close the editor.",
        "The preview stops while detached and resumes on reappearance. A stale cover or confirmation response cannot complete newer work. This editor makes no server calls."
    ]

    func testInitialCropClipLengthPlaybackAndProgressiveFilmstrip() throws {
        let flow = try Flow(duration: 20)
        XCTAssertEqual(flow.number("rangeEnd"), 0.5)
        XCTAssertEqual(flow.calls.map(\.name), ["thumbnails", "playback"])
        XCTAssertEqual(VideoAvatarFlowTests.record(flow.calls[0].arguments[0])?["x"]?.asDouble, 148)
        XCTAssertEqual(VideoAvatarFlowTests.record(flow.calls[0].arguments[0])?["side"]?.asDouble, 380)
        XCTAssertEqual(VideoAvatarFlowTests.record(flow.calls[0].arguments[1])?["width"]?.asDouble, 675)
        XCTAssertEqual(flow.calls[0].arguments[2].asInt, 9)
        flow.assertPlayback(start: 0, end: 0.5, position: 0, playing: true)
        flow.updatePosition?(.double(0.28))
        flow.updateFilmstrip?(.record(["revision": .int(2), "count": .int(9)]))
        _ = flow.runtime.flush()
        XCTAssertEqual(flow.number("playhead"), 0.28)
        XCTAssertTrue(flow.images.contains("videoAvatar:thumb:8:2"))
        XCTAssertNotNil(flow.element("set"))
        XCTAssertNotNil(flow.element("cancel"))
    }

    func testCropDragCornerClampAndDoubleClickReset() throws {
        let flow = try Flow()
        try flow.pointer("crop", "down", x: 150, y: 4)
        try flow.pointer("crop", "drag", x: 450, y: 250)
        try flow.pointer("crop", "up", x: 450, y: 250)
        XCTAssertEqual(flow.crop?["side"]?.asDouble, 150)
        XCTAssertEqual(flow.crop?["x"]?.asDouble, 378)
        XCTAssertEqual(flow.crop?["y"]?.asDouble, 230)

        try flow.pointer("crop", "down", x: 425, y: 285)
        try flow.pointer("crop", "drag", x: 465, y: 230)
        try flow.pointer("crop", "up", x: 465, y: 230)
        XCTAssertEqual(flow.crop?["x"]?.asDouble, 418)
        XCTAssertEqual(flow.crop?["y"]?.asDouble, 175)
        XCTAssertEqual(VideoAvatarFlowTests.record(flow.last("thumbnails")?.arguments[0])?["x"]?.asDouble, 418)

        try flow.pointer("crop", "down", x: 460, y: 200)
        try flow.pointer("crop", "up", x: 460, y: 200, clicks: 2)
        XCTAssertEqual(flow.crop?["x"]?.asDouble, 148)
        XCTAssertEqual(flow.crop?["side"]?.asDouble, 380)
        XCTAssertEqual(flow.calls.filter { $0.name == "thumbnails" }.count, 4)
    }

    func testTrimBoundsSlidingAndPlaybackResumption() throws {
        let flow = try Flow(duration: 20)
        try flow.pointer("timeline", "down", x: 189)
        try flow.pointer("timeline", "drag", x: 225)
        XCTAssertEqual(flow.number("rangeEnd"), 0.5)
        try flow.pointer("timeline", "drag", x: 171.3)
        XCTAssertEqual(flow.number("rangeEnd"), 0.45, accuracy: 0.00001)
        try flow.pointer("timeline", "up", x: 171.3)
        flow.assertPlayback(start: 0, end: 0.45, position: 0, playing: true)

        try flow.pointer("timeline", "down", x: 5)
        try flow.pointer("timeline", "drag", x: 150.14)
        XCTAssertEqual(flow.number("rangeStart"), 0)
        try flow.pointer("timeline", "drag", x: 40.4)
        XCTAssertEqual(flow.number("rangeStart"), 0.1, accuracy: 0.00001)
        flow.assertPlayback(start: 0.1, end: 0.45, position: 0.1, playing: false)
        try flow.pointer("timeline", "up", x: 40.4)
        flow.assertPlayback(start: 0.1, end: 0.45, position: 0.1, playing: true)

        try flow.pointer("timeline", "down", x: 85)
        try flow.pointer("timeline", "drag", x: 200)
        XCTAssertEqual(flow.number("rangeEnd") - flow.number("rangeStart"), 0.35, accuracy: 0.00001)
        XCTAssertEqual(flow.runtime.value(of: "paused"), .bool(true))
        try flow.pointer("timeline", "up", x: 200)
        flow.assertPlayback(start: flow.number("rangeStart"), end: flow.number("rangeEnd"), position: flow.number("rangeStart"), playing: true)
    }

    func testClickAndHoldCoverPreviewAnimationSeekAndInvalidation() throws {
        let flow = try Flow()
        var timers: [(delay: Double, fire: () -> Void)] = []
        flow.runtime.actionTimerClock = { _, delay, fire in
            timers.append((delay, fire))
            return {}
        }
        try flow.pointer("timeline", "down", x: 185)
        try flow.pointer("timeline", "hold", x: 185)
        flow.assertPlayback(start: 0, end: 1, position: 0.5, playing: false)
        try flow.pointer("timeline", "drag", x: 96.5)
        flow.assertPlayback(start: 0, end: 1, position: 0.25, playing: false)
        try flow.pointer("timeline", "up", x: 96.5)
        XCTAssertEqual(flow.number("still"), 0.25)
        XCTAssertEqual(flow.runtime.value(of: "preview"), .string("loading"))
        XCTAssertEqual(flow.last("preview")?.arguments.last, .bool(true))
        XCTAssertEqual(flow.last("preview")?.arguments[4].asDouble, 0)
        XCTAssertEqual(flow.last("preview")?.arguments[5].asDouble, 1)
        flow.event("previewReady", [.int(1), .bool(true)])
        XCTAssertEqual(flow.runtime.value(of: "preview"), .string("flash"))
        XCTAssertNotNil(flow.element("cover"))
        XCTAssertEqual(timers.map(\.delay), [0.8, 1.1])
        try XCTUnwrap(timers.first).fire()
        _ = flow.runtime.flush()
        XCTAssertEqual(flow.runtime.value(of: "preview"), .string("flying"))
        try XCTUnwrap(timers.last).fire()
        _ = flow.runtime.flush()
        XCTAssertEqual(flow.runtime.value(of: "preview"), .string("settled"))
        flow.assertPlayback(start: 0, end: 1, position: 0.25, playing: true)
        try flow.tap("cover")
        flow.assertPlayback(start: 0, end: 1, position: 0.25, playing: true)

        try flow.pointer("timeline", "down", x: 5)
        try flow.pointer("timeline", "drag", x: 111.2)
        XCTAssertEqual(flow.runtime.value(of: "still"), .null)
        XCTAssertEqual(flow.last("preview")?.arguments[1], .null)
        flow.event("previewReady", [.int(1), .bool(true)])
        XCTAssertNil(flow.element("cover"))
        try flow.pointer("timeline", "up", x: 111.2)
        flow.assertPlayback(start: 0.3, end: 1, position: 0.3, playing: true)

        try flow.pointer("timeline", "down", x: 185)
        try flow.pointer("timeline", "up", x: 185)
        XCTAssertEqual(flow.number("still"), 0.5)
        flow.updatePosition?(.double(0.5))
        flow.event("previewDone", [.int(3), .bool(false)])
        XCTAssertEqual(flow.runtime.value(of: "preview"), .string("none"))
        flow.assertPlayback(start: 0.3, end: 1, position: 0.5, playing: true)
    }

    func testClickingCoverDuringFlashSuppressesAutomaticResume() throws {
        let flow = try Flow()
        XCTAssertEqual(flow.element("timeline")?.style.accessibilityLabel, "VoiceOver.Media.TrimmedRange")
        try flow.pointer("timeline", "activate", x: 0)
        flow.event("previewReady", [.int(1), .bool(true)])
        try flow.pointer("crop", "down", x: 300, y: 200)
        try flow.pointer("crop", "up", x: 300, y: 200)
        flow.assertPlayback(start: 0, end: 1, position: 0.5, playing: false)
        let callCount = flow.calls.count
        flow.event("previewFly", [.int(1)])
        flow.event("previewDone", [.int(1), .bool(true)])
        XCTAssertEqual(flow.calls.count, callCount)
        XCTAssertEqual(flow.runtime.value(of: "paused"), .bool(true))
        XCTAssertEqual(flow.runtime.value(of: "preview"), .string("settled"))
        try flow.pointer("timeline", "down", x: 185)
        try flow.pointer("timeline", "up", x: 185)
        flow.assertPlayback(start: 0, end: 1, position: 0, playing: true)
    }

    func testCropRefreshesCoverAndDetachReappearRestoresPlayback() throws {
        let flow = try Flow()
        try flow.pointer("timeline", "down", x: 185)
        try flow.pointer("timeline", "up", x: 185)
        flow.event("previewReady", [.int(1), .bool(true)])
        flow.event("previewDone", [.int(1), .bool(true)])
        try flow.pointer("crop", "down", x: 150, y: 4)
        try flow.pointer("crop", "drag", x: 200, y: 10)
        XCTAssertEqual(flow.last("preview")?.arguments[1].asDouble, 0.5)
        XCTAssertEqual(flow.last("preview")?.arguments.last, .bool(false))
        flow.event("previewReady", [.int(2), .bool(false)])
        XCTAssertEqual(flow.runtime.value(of: "preview"), .string("settled"))
        try flow.pointer("crop", "detach", x: 0)
        XCTAssertEqual(flow.calls.last?.name, "stop")
        flow.event("reappear")
        XCTAssertEqual(flow.calls.suffix(3).map(\.name), ["thumbnails", "preview", "playback"])
        flow.assertPlayback(start: 0, end: 1, position: 0, playing: true)
    }

    func testExportArgumentsReturnRetryAndSingleApprovedResult() throws {
        let flow = try Flow(duration: 20)
        XCTAssertEqual(flow.document.meta["returnKey"], .string("submit"))
        try flow.pointer("timeline", "down", x: 96.5)
        try flow.pointer("timeline", "up", x: 96.5)
        try flow.tap("set")
        let export = try XCTUnwrap(flow.last("export"))
        XCTAssertEqual(export.arguments[0].asInt, 1)
        XCTAssertEqual(VideoAvatarFlowTests.record(export.arguments[1])?["side"]?.asDouble, 380)
        XCTAssertEqual(VideoAvatarFlowTests.record(export.arguments[2])?["height"]?.asDouble, 380)
        XCTAssertEqual(export.arguments[3].asDouble, 0)
        XCTAssertEqual(export.arguments[4].asDouble, 0.5)
        XCTAssertEqual(export.arguments[5].asDouble, 0.25)
        XCTAssertNil(flow.last("done"))
        flow.event("submit")
        XCTAssertEqual(flow.last("export")?.arguments[0].asInt, 2)
        flow.event("exportApproved", [.int(1)])
        XCTAssertNil(flow.last("done"))
        flow.event("exportApproved", [.int(2)])
        flow.event("exportApproved", [.int(2)])
        flow.event("submit")
        XCTAssertEqual(flow.calls.suffix(2).map(\.name), ["stop", "done"])
        XCTAssertEqual(flow.calls.filter { $0.name == "done" }.map(\.arguments), [[.int(2)]])
        XCTAssertEqual(flow.runtime.value(of: "closed"), .bool(true))
    }

    func testCancelClosesWithoutExportAndOutsideDismissalIsDisabled() throws {
        let flow = try Flow()
        XCTAssertEqual(flow.document.meta["closable"], .bool(false))
        XCTAssertEqual(flow.document.meta["backdrop"], .string("blur"))
        XCTAssertFalse(flow.runtime.handle("escape"))
        try flow.tap("cancel")
        XCTAssertEqual(flow.calls.suffix(2).map(\.name), ["stop", "done"])
        XCTAssertEqual(flow.last("done")?.arguments, [.null])
        XCTAssertNil(flow.last("export"))
        flow.event("exportApproved", [.int(0)])
        XCTAssertEqual(flow.calls.filter { $0.name == "done" }.count, 1)
    }

    private static func record(_ value: Value?) -> LoomRecord? {
        guard case let .record(fields)? = value else { return nil }
        return fields
    }

    private struct Call {
        let name: String
        let arguments: [Value]
    }

    private final class Flow {
        let document: Document
        private(set) var runtime: LoomRuntime!
        private(set) var calls: [Call] = []
        var updatePosition: ((Value) -> Void)?
        var updateFilmstrip: ((Value) -> Void)?

        init(duration: Double = 10) throws {
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let url = root.appendingPathComponent("AvatarEditorUI/Sources/AvatarEditorUI/Loom/avatar.video.loom")
            let libraries = LoomTelegramLibraries.registry()
            document = try Document(data: LoomCompiler.compile(String(contentsOf: url, encoding: .utf8), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
            libraries.implementAsync("ui.request") { [weak self] arguments, call in
                if case let .list(items)? = arguments.first, let name = items.first?.asString {
                    self?.calls.append(Call(name: name, arguments: Array(items.dropFirst())))
                }
                call.reply(.null)
            }
            libraries.implementAction("ui.done") { [weak self] arguments, _ in
                self?.calls.append(Call(name: "done", arguments: arguments))
            }
            runtime = LoomRuntime(document: document, libraries: libraries, trust: .app)
            updatePosition = { [weak runtime] in runtime?.set("playhead", $0) }
            updateFilmstrip = { [weak runtime] in runtime?.set("filmstrip", $0) }
            runtime.set("video", .record(["width": .int(640), "height": .int(360), "duration": .double(duration)]))
            runtime.activateSources()
            event("appear")
        }

        var crop: LoomRecord? { VideoAvatarFlowTests.record(runtime.value(of: "crop")) }

        var images: [String] {
            var result: [String] = []
            runtime.root.forEachDescendant { result.append($0.style.image) }
            return result
        }

        func number(_ slot: String) -> Double { runtime.value(of: slot)?.asDouble ?? .nan }

        func last(_ name: String) -> Call? { calls.last { $0.name == name } }

        func element(_ id: String) -> Element? {
            var result: Element?
            runtime.root.forEachDescendant { if $0.style.id == id { result = $0 } }
            return result
        }

        func event(_ name: String, _ arguments: [Value] = []) {
            XCTAssertTrue(runtime.handle(name, arguments))
            _ = runtime.flush()
        }

        func tap(_ id: String) throws {
            let element = try XCTUnwrap(element(id))
            let action = try XCTUnwrap(element.style.onTap)
            runtime.perform(action: action, on: element)
            _ = runtime.flush()
        }

        func pointer(_ id: String, _ phase: String, x: Double, y: Double = 10, clicks: Int = 0) throws {
            let element = try XCTUnwrap(element(id))
            XCTAssertNotNil(element.style.onPress)
            XCTAssertNotNil(element.style.onDrag)
            let handler = id == "crop" ? "cropPointer" : "timelinePointer"
            let send = { (phase: String, clicks: Int) in
                self.runtime.handle(handler, [.record(["phase": .string(phase), "x": .double(x), "y": .double(y), "clicks": .int(clicks)])])
            }
            switch phase {
            case "detach":
                runtime.handle("disappear", [])
            case "up" where clicks == 2:
                send("up", 1)
                send("double", 2)
            default:
                send(phase, clicks)
            }
            _ = runtime.flush()
        }

        func assertPlayback(start: Double, end: Double, position: Double, playing: Bool, file: StaticString = #filePath, line: UInt = #line) {
            let arguments = last("playback")?.arguments ?? []
            guard arguments.count == 4 else { return XCTFail("Missing playback action", file: file, line: line) }
            XCTAssertEqual(arguments[0].asDouble ?? .nan, start, accuracy: 0.00001, file: file, line: line)
            XCTAssertEqual(arguments[1].asDouble ?? .nan, end, accuracy: 0.00001, file: file, line: line)
            XCTAssertEqual(arguments[2].asDouble ?? .nan, position, accuracy: 0.00001, file: file, line: line)
            XCTAssertEqual(arguments[3], .bool(playing), file: file, line: line)
        }
    }
}
