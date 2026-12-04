import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

// Legacy behaviour (S-252):
// - VideoRecorderModalController.swift:73-74: attach the capture session to the mirrored preview and start capture on load
// - VideoRecorderModalView.swift:47: show the default video-message placeholder until recording starts
// - VideoRecorderModalController.swift:77-79: forward reply-composer preview commands (trim range, seek, play) to the paused player
// - VideoRecorderModalController.swift:89-95: recording/resume marks analytics started+resumed, shows live camera and runs the duration timer
// - VideoRecorderModalController.swift:96-100: pause marks analytics paused, stops the timer, keeps the ring and loops the paused composition
// - VideoRecorderModalController.swift:101-102: a made thumbnail is blurred and saved to video_last_thumbnail.jpg
// - VideoRecorderModalController.swift:85-88: finished stops the timer, shows the looping final video, fades the ring and stops capture
// - VideoRecorderModalController.swift:103-106: stopped stops capture and dismisses without resetting the composer
// - VideoRecorderModalController.swift:107-112: failed marks a preparation failure, stops capture, resets the composer and dismisses
// - VideoRecorderModalController.swift:133: the ring shows duration / videoMessageMaxDuration
// - VideoRecorderModalController.swift:134-151: at the duration limit while recording (not paused, once) prepare a durationLimit submission, stop, send through sendRecordedMedia (or end the request and sendMedia), reset the composer and dismiss
// - VideoRecorderModalController.swift:180-184: Escape cancels the recording, resets the composer and dismisses
// - VideoRecorderModalController.swift:122-128,175-177,189-195: no first responder, not closable by click, clear background
// - ChatController.swift / StoryModalController.swift: chat and story replies open the recorder with their send callbacks and composer reset

final class VideoRecorderFlowTests: XCTestCase {
    private static let legacyBehaviors = [
        "Appearance: mount the circular placeholder, attach the mirrored camera and start capture",
        "Recording and resume: mark analytics started and resumed, show the live preview and watch elapsed time",
        "Thumbnail: blur and save the frame without interrupting capture",
        "Pause: mark analytics paused, freeze the ring and play the paused composition",
        "Trim preview: seek without playback while dragging, seek and loop the applied range, refresh after trim export",
        "Finalizing and finished: stop the duration updates, show the looping final video and fade out the ring, stop capture",
        "Stopped: stop capture and dismiss without resetting the composer",
        "Failed: mark a preparation failure, stop capture, reset the composer and dismiss",
        "Escape: cancel and discard, stop capture, reset the composer and dismiss",
        "Duration limit: stop once, prepare analytics for durationLimit and dispatch the original send callback after finalization, reset the composer and dismiss on acceptance",
        "Submission guards: do not submit prematurely, while paused, during another submission, or after closure",
        "Manual record release, confirmation, pause/resume, trim export and send flight stay in the chat and story recording controls"
    ]

    func testAppearanceRecordingThumbnailPauseTrimAndResume() throws {
        let flow = try Flow()
        XCTAssertEqual(flow.calls, [.init("start")])
        XCTAssertEqual(flow.durationSubscriptions, [false])
        LayoutEngine(measurer: FixedMeasurer()).layout(flow.runtime.root, in: CGSize(width: 300, height: 300))
        XCTAssertEqual(flow.element("preview")?.frame, CGRect(x: 18, y: 18, width: 264, height: 264))
        XCTAssertEqual(flow.element("progress")?.frame, CGRect(x: 10, y: 10, width: 281, height: 281))
        flow.status("startingRecording")
        XCTAssertEqual(flow.calls, [.init("start")])

        flow.status("recording")
        XCTAssertEqual(flow.phase, "recording")
        XCTAssertEqual(flow.calls.last, .init("showLive"))
        XCTAssertEqual(flow.durationSubscriptions, [false, true])
        flow.elapsed(15)
        XCTAssertEqual(flow.progress, 0.25)

        flow.status("madeThumbnail")
        XCTAssertEqual(flow.calls.last, .init("saveThumbnail"))
        XCTAssertEqual(flow.phase, "recording")
        XCTAssertEqual(flow.progress, 0.25)
        flow.trim(range: nil, seek: 3, play: false)
        XCTAssertEqual(flow.calls.last, .init("saveThumbnail"))

        flow.status("paused")
        XCTAssertEqual(flow.phase, "paused")
        XCTAssertEqual(flow.calls.last, .init("showPaused"))
        XCTAssertEqual(flow.durationSubscriptions, [false, true, false])
        XCTAssertEqual(flow.progress, 0.25)
        let bounds: Value = .list([.double(2), .double(10)])
        flow.trim(range: nil, seek: 10, play: false)
        flow.trim(range: 2..<10, seek: 2, play: true)
        flow.trim(range: 2..<10, seek: 2, play: true)
        flow.status("paused")
        XCTAssertEqual(Array(flow.calls.suffix(4)), [
            .init("seekPreview", [.null, .double(10), .bool(false)]),
            .init("seekPreview", [bounds, .double(2), .bool(true)]),
            .init("seekPreview", [bounds, .double(2), .bool(true)]),
            .init("showPaused")
        ])

        flow.status("recording")
        XCTAssertEqual(flow.phase, "recording")
        XCTAssertEqual(flow.calls.last, .init("showLive"))
        XCTAssertEqual(flow.durationSubscriptions, [false, true, false, true])
        flow.elapsed(30)
        XCTAssertEqual(flow.progress, 0.5)
    }

    func testFinishingIgnoresDurationAndFinishedKeepsThePreview() throws {
        let flow = try Flow()
        flow.status("recording")
        flow.status("stoppingRecording")
        flow.elapsed(60)
        XCTAssertEqual(flow.phase, "finishing")
        XCTAssertEqual(flow.durationSubscriptions, [false, true, false])
        XCTAssertEqual(flow.calls, [.init("start"), .init("showLive")])

        flow.status("finishRecording")
        XCTAssertEqual(flow.phase, "finished")
        XCTAssertEqual(Array(flow.calls.suffix(2)), [.init("showFinished"), .init("stopCapture")])
        XCTAssertNotNil(flow.element("preview"))
        XCTAssertNil(flow.element("progress"))
        XCTAssertEqual(flow.runtime.value(of: "closed"), .bool(false))
    }

    func testStoppedDismissesWithoutComposerReset() throws {
        let flow = try Flow()
        flow.status("recording")
        flow.status("stopped")
        flow.status("failed")
        XCTAssertEqual(Array(flow.calls.dropFirst(2)), [.init("stopCapture"), .init("done", [.string("stopped")])])
        XCTAssertEqual(flow.durationSubscriptions, [false, true, false])
        XCTAssertEqual(flow.runtime.value(of: "closed"), .bool(true))
    }

    func testFailureStopsCaptureAndReturnsFailureForComposerReset() throws {
        let flow = try Flow()
        flow.status("recording")
        flow.status("failed")
        XCTAssertEqual(Array(flow.calls.dropFirst(2)), [.init("fail"), .init("stopCapture"), .init("done", [.string("failed")])])
        XCTAssertEqual(flow.durationSubscriptions, [false, true, false])
        XCTAssertEqual(flow.runtime.value(of: "closed"), .bool(true))
    }

    func testEscapeDiscardsThenReturnsCancellationForComposerReset() throws {
        let flow = try Flow()
        flow.status("paused")
        XCTAssertTrue(flow.runtime.handle("escape"))
        _ = flow.runtime.flush()
        flow.status("stopped")
        XCTAssertEqual(Array(flow.calls.dropFirst(2)), [.init("cancel"), .init("stopCapture"), .init("done", [.string("cancelled")])])
        XCTAssertEqual(flow.runtime.value(of: "closed"), .bool(true))
    }

    func testDurationLimitSubmitsOnceWhileRecordingAndDismissesAfterAcceptance() throws {
        let flow = try Flow()
        flow.status("recording")
        flow.elapsed(59.9)
        XCTAssertEqual(flow.calls, [.init("start"), .init("showLive")])

        flow.status("paused")
        flow.elapsed(60)
        XCTAssertEqual(flow.calls.last, .init("showPaused"))
        flow.status("recording")
        flow.elapsed(60)
        flow.elapsed(60.1)
        XCTAssertEqual(flow.progress, 1)
        XCTAssertEqual(flow.calls.filter { $0.name == "submitAtLimit" }, [.init("submitAtLimit", [.string("limitRequested")])])
        XCTAssertEqual(flow.runtime.value(of: "limitPending"), .bool(true))
        XCTAssertEqual(flow.runtime.value(of: "closed"), .bool(false))
        XCTAssertTrue(flow.runtime.handle("escape"))
        XCTAssertEqual(flow.calls.last?.name, "submitAtLimit")

        try flow.replyToLimit(accepted: true)
        flow.status("finishRecording")
        XCTAssertEqual(Array(flow.calls.suffix(2)), [.init("stopCapture"), .init("done", [.string("submitted")])])
        XCTAssertEqual(flow.runtime.value(of: "closed"), .bool(true))
        XCTAssertEqual(flow.durationSubscriptions.last, false)
    }

    func testDeclinedLimitSubmissionKeepsRecorderOpenAndAllowsRetry() throws {
        let flow = try Flow()
        flow.status("recording")
        flow.elapsed(60)
        try flow.replyToLimit(accepted: false)
        XCTAssertEqual(flow.runtime.value(of: "closed"), .bool(false))
        XCTAssertEqual(flow.runtime.value(of: "limitPending"), .bool(false))
        XCTAssertEqual(flow.durationSubscriptions, [false, true, false, true])

        flow.elapsed(60.1)
        try flow.replyToLimit(accepted: true)
        XCTAssertEqual(flow.calls.filter { $0.name == "submitAtLimit" }.count, 2)
        XCTAssertEqual(flow.calls.last, .init("done", [.string("submitted")]))
    }

    func testEscapeAfterFinishedStillDiscardsAndResetsComposer() throws {
        let flow = try Flow()
        flow.status("recording")
        flow.status("finishRecording")
        XCTAssertTrue(flow.runtime.handle("escape"))
        _ = flow.runtime.flush()
        XCTAssertEqual(Array(flow.calls.suffix(3)), [.init("cancel"), .init("stopCapture"), .init("done", [.string("cancelled")])])
        XCTAssertEqual(flow.runtime.value(of: "closed"), .bool(true))
    }

    private struct Call: Equatable {
        let name: String
        let arguments: [Value]

        init(_ name: String, _ arguments: [Value] = []) {
            self.name = name
            self.arguments = arguments
        }
    }

    private final class Flow {
        private(set) var runtime: LoomRuntime!
        private(set) var calls: [Call] = []
        private(set) var durationSubscriptions: [Bool] = []
        private var updateStatus: ((Value) -> Void)?
        private var updateElapsed: ((Value) -> Void)?
        private var updateTrim: ((Value) -> Void)?
        private var statusRevision = 0
        private var trimRevision = 0
        private var limitReply: ((Bool) -> Void)?

        init() throws {
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let url = root.appendingPathComponent("MediaRecorderUI/Sources/MediaRecorderUI/Loom/recorder.video.loom")
            let libraries = LoomTelegramLibraries.registry()
            let document = try Document(data: LoomCompiler.compile(
                String(contentsOf: url, encoding: .utf8),
                prelude: LoomPrelude.telegram, libraries: libraries, trust: .app
            ).encoded())
            libraries.implementSource("videoRecorder.status") { [weak self] _, _, update in
                self?.updateStatus = update
                return {}
            }
            libraries.implementSource("videoRecorder.duration") { [weak self] args, _, update in
                let active = args[0].isTruthy
                self?.durationSubscriptions.append(active)
                guard active else { return {} }
                self?.updateElapsed = update
                return { [weak self] in self?.updateElapsed = nil }
            }
            libraries.implementSource("videoRecorder.previewCommands") { [weak self] _, _, update in
                self?.updateTrim = update
                return {}
            }
            for name in ["start", "showLive", "showPaused", "showFinished", "seekPreview", "saveThumbnail", "stopCapture", "fail", "cancel"] {
                libraries.implementAction("videoRecorder.\(name)") { [weak self] args, _ in
                    self?.calls.append(.init(name, args))
                }
            }
            libraries.implementAction("videoRecorder.submitAtLimit") { [weak self] args, call in
                self?.calls.append(.init("submitAtLimit", args))
                self?.limitReply = { accepted in call.send(args[0].text, [.bool(accepted)]) }
            }
            libraries.implementAction("ui.done") { [weak self] args, _ in
                self?.calls.append(.init("done", args))
            }
            runtime = LoomRuntime(document: document, libraries: libraries, trust: .app)
            runtime.activateSources()
            _ = runtime.flush()
            XCTAssertTrue(runtime.handle("appear"))
            _ = runtime.flush()
        }

        var phase: String? { runtime.value(of: "phase")?.asString }
        var progress: Double? { element("progress")?.style.progress }

        func element(_ id: String) -> Element? {
            var match: Element?
            runtime.root.forEachDescendant { if $0.style.id == id { match = $0 } }
            return match
        }

        func status(_ kind: String) {
            statusRevision += 1
            updateStatus?(.record(["kind": .string(kind), "revision": .int(statusRevision)]))
            _ = runtime.flush()
        }

        func trim(range: Range<Double>?, seek: Double, play: Bool) {
            trimRevision += 1
            let trimRange = range.map {
                Value.record(["lowerBound": .double($0.lowerBound), "upperBound": .double($0.upperBound)])
            }
            updateTrim?(.record([
                "trimRange": trimRange ?? .null,
                "seekTo": .double(seek),
                "play": .bool(play),
                "revision": .int(trimRevision)
            ]))
            _ = runtime.flush()
        }

        func elapsed(_ duration: Double) {
            updateElapsed?(.double(duration))
            _ = runtime.flush()
        }

        func replyToLimit(accepted: Bool) throws {
            let reply = try XCTUnwrap(limitReply)
            limitReply = nil
            reply(accepted)
            let dispatched = XCTestExpectation(description: "Limit decision delivered to Loom")
            DispatchQueue.main.async { dispatched.fulfill() }
            XCTAssertEqual(XCTWaiter.wait(for: [dispatched], timeout: 1), .completed)
            _ = runtime.flush()
        }
    }
}
