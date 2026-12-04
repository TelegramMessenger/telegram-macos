import Foundation
import LoomCore
@testable import VideoAvatarFixture

func videoAvatarExamples() -> [ScreenExample] {
    func example(_ name: String, duration: Double, frameCount: Int, caption: String = "",
                 size: CGSize = CGSize(width: 720, height: 581), scale: CGFloat = 2,
                 videoSize: CGSize = CGSize(width: 640, height: 360), position: Value = .int(0),
                 state: [String: Value] = [:], timeline: Value? = nil) -> ScreenExample {
        let pointer: Value = .record(["phase": .string("unknown"), "x": .int(185), "y": .int(10), "clicks": .int(0)])
        return ScreenExample(name: name, state: state, functions: [
            "videoAvatar.position": position,
            "videoAvatar.filmstrip": .record(["revision": .int(frameCount == 0 ? 0 : 2), "count": .int(frameCount)]),
        ], events: [
            "appear": [], "reappear": [], "submit": [], "cancel": [],
            "timelinePointer": [timeline ?? pointer], "cropPointer": [pointer],
            "previewReady": [.int(1), .bool(true)], "previewFly": [.int(1)],
            "previewDone": [.int(1), .bool(false)], "exportApproved": [.int(1)],
        ], makeInitialState: {
            videoAvatarInitialState(size: size, scale: scale, caption: caption, videoSize: videoSize, duration: duration)
        })
    }

    let leftTrim: Value = .record(["kind": .string("left"), "x": .int(5), "moved": .bool(false), "holding": .bool(false)])
    let dragTrim: Value = .record(["phase": .string("drag"), "x": .double(40.4)])
    return [
        example("empty filmstrip and caption", duration: 0.001, frameCount: 0),
        example("one frame and a subsecond clip", duration: 0.5, frameCount: 1, caption: FixtureDomain.strings[1], scale: 1,
                state: ["trimDrag": leftTrim], timeline: dragTrim),
        example("portrait crop and long caption", duration: 5, frameCount: 9, caption: FixtureDomain.strings[2],
                videoSize: CGSize(width: 360, height: 640), position: .double(0.75),
                state: ["trimDrag": leftTrim], timeline: dragTrim),
        example("ten second clip and a right to left caption", duration: 10, frameCount: 9, caption: FixtureDomain.strings[3],
                size: CGSize(width: 319, height: 401), scale: 0.75),
        example("trimmed long clip with an unknown position", duration: 600, frameCount: 7,
                size: CGSize(width: 301, height: 401), scale: 1.5, position: .null),
        example("narrow viewport and a chosen cover", duration: 20, frameCount: 1,
                size: CGSize(width: 43, height: 200), state: [
                    "still": .double(0.25), "preview": .string("settled"), "previewRequest": .int(1),
                    "previewRevision": .int(1), "paused": .bool(true),
                ]),
        example("waiting for cover generation", duration: 8, frameCount: 9,
                position: .double(0.5), state: [
                    "still": .double(0.5), "preview": .string("loading"), "previewRequest": .int(1),
                    "paused": .bool(true), "seeking": .bool(true), "resumeAfterPreview": .bool(true),
                ]),
        example("flashing cover and pending approval", duration: 42.25, frameCount: 9, state: [
            "still": .double(0.125), "preview": .string("flash"), "previewRequest": .int(1),
            "previewRevision": .int(1), "exportRequest": .int(1),
        ]),
    ]
}
