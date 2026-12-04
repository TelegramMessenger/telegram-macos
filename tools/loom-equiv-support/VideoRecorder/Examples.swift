import CoreGraphics
import LoomCore
import LoomUI
import VideoRecorderFixture

func videoRecorderExamples() -> [ScreenExample] {
    enum Step {
        case status(VideoCameraRecordingStatus)
        case elapsed(Double)
        case trim(VideoRecorderPreviewCommand)
        case escape
    }

    func example(_ name: String, _ steps: [Step] = [], limit: Value = 60, accepted: Bool? = nil,
                 status: Value? = nil) -> ScreenExample {
        let functions: [String: Value] = status.map { ["videoRecorder.status": $0] } ?? [:]
        return ScreenExample(name: name, state: ["limit": limit], functions: functions,
                             events: ["appear": [], "escape": []], observedSlots: ["phase", "closed", "limitPending"],
                             makeLibrary: { log in
            let recorder = RecorderFixture()
            let libraries = RecorderFixture.libraries(for: recorder)
            libraries.implementAction("videoRecorder.start") { _, call in
                guard let view = call.origin as? LoomView else {
                    log.failure = "Missing recorder view"
                    return
                }
                log.finish = { [weak view, weak log] in
                    guard let runtime = view?.runtime, let log else { return }
                    for step in steps {
                        switch step {
                        case let .status(status): recorder.publish(status)
                        case let .elapsed(duration): recorder.publish(duration)
                        case let .trim(command): recorder.publish(command)
                        case .escape: _ = runtime.handle("escape")
                        }
                        _ = runtime.flush()
                        var progress: Value = .null
                        runtime.root.forEachDescendant { element in
                            if element.style.id == "progress" {
                                progress = element.style.progress.map(Value.double) ?? .null
                            }
                        }
                        log.effect("progress", [progress])
                    }
                }
            }
            libraries.implementAction("videoRecorder.submitAtLimit") { arguments, call in
                if let accepted { call.send(arguments[0].text, [.bool(accepted)]) }
            }
            return libraries
        })
    }

    let thumbnail = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                              space: CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!
    let paused = Step.status(.paused(info: .init(path: "clip.mov")))
    let pausedLong = Step.status(.paused(info: .init(path: String(repeating: "segment-", count: 100) + ".mov")))
    let pausedRTL = Step.status(.paused(info: .init(path: "\u{0645}\u{0642}\u{0637}\u{0639}.mov")))
    let drag = Step.trim(.init(trimRange: nil, seekTo: 10, play: false))
    let apply = Step.trim(.init(trimRange: 2..<10, seekTo: 2, play: true))
    let emptyRange = Step.trim(.init(trimRange: 0..<0, seekTo: 0, play: true))
    let unboundedRange = Step.trim(.init(trimRange: 0..<Double.infinity, seekTo: Double.infinity, play: false))
    let finished = Step.status(.finishRecording(path: "clip.mov", duration: 45, id: nil, thumb: thumbnail))
    let recording = Step.status(.recording)

    return [
        example("idle"),
        example("missing-status", status: .null),
        example("unknown-status", status: .record(["kind": "unknown", "revision": 1])),
        example("starting", [.status(.startingRecording)]),
        example("recording-without-duration", [recording]),
        example("recording-at-zero", [recording, .elapsed(0)]),
        example("recording-below-limit", [recording, .elapsed(59.9)]),
        example("thumbnail", [recording, .elapsed(15), .status(.madeThumbnail(thumbnail))]),
        example("paused-without-trim", [recording, .elapsed(15), paused]),
        example("one-trim-command", [paused, apply]),
        example("many-trim-commands-and-paused-paths", [recording, drag, paused, drag, apply, apply, pausedLong, emptyRange, pausedRTL, unboundedRange]),
        example("resume", [recording, .elapsed(15), paused, apply, recording, .elapsed(30), drag]),
        example("finishing", [recording, .elapsed(45), .status(.stoppingRecording), .elapsed(60), apply]),
        example("finished", [recording, .elapsed(45), .status(.stoppingRecording), finished]),
        example("stopped", [recording, .status(.stopped(thumb: nil)), .status(.failed), .escape]),
        example("failed", [recording, .status(.failed), .status(.stopped(thumb: thumbnail)), .escape]),
        example("escape-after-finish", [finished, .escape]),
        example("limit-pending", [recording, .elapsed(60), .elapsed(61), .escape]),
        example("limit-accepted", [recording, .elapsed(60)], accepted: true),
        example("limit-declined", [recording, .elapsed(60)], accepted: false),
        example("custom-limit", [recording, .elapsed(1.25), .elapsed(2.5)], limit: 2.5, accepted: true),
    ]
}
