import Foundation
import LoomCore
import LoomTelegram
@testable import VideoEditorFixture

func videoEditorExamples() -> [ScreenExample] {
    let original = EditedVideoData(originalUrl: URL(fileURLWithPath: "/sample.mp4"), trimStart: 0, trimEnd: 6)
    func example(_ name: String, side: Int, quality: EditVideoQuality? = nil, muted: Bool = false,
                 audio: Bool = true, initial: EditedVideoData? = nil, edits: (inout EditedVideoData) -> Void = { _ in }) -> ScreenExample {
        var data = original
        data.quality = quality
        data.isMuted = muted
        edits(&data)
        let sample = VideoEditorSample(displaySize: CGSize(width: 0, height: side), data: data,
                                       initialData: initial, hasAudio: audio, duration: 6)
        return ScreenExample(name: name, functions: ["videoTrim.state": .null], events: [
            "quality": [], "qualityPicked": ["unknown"], "done": [], "cancel": [],
        ], makeLibrary: { _ in
            let libraries = LoomLibraries([LoomTelegramLibraries.videoEditor])
            libraries.implementSource("videoEditor.state") { _, _, update in
                sample.publish(update)
                return {}
            }
            return libraries
        })
    }
    let initial = ScreenExample(name: "initial", functions: ["videoTrim.state": .null], events: ["quality": []], makeLibrary: { _ in
        let libraries = LoomLibraries([LoomTelegramLibraries.videoEditor])
        libraries.implementSource("videoEditor.state") { _, _, _ in {} }
        return libraries
    })
    var edited = original
    edited.entities = [EditImageCanvasEntity()]
    return [
        initial, example("gif", side: 1920, muted: true), example("silent-muted", side: 0, muted: true, audio: false),
        example("selected-above-maximum", side: 320, quality: .veryHigh),
        example("existing-edit", side: 640, initial: edited) { $0.entities = edited.entities },
        example("removed-edit", side: 640, initial: edited),
        example("paint-and-tools", side: 640) {
            $0.paintings = [EditImageDrawTouch()]
            $0.tools = [.exposure: -1]
        },
        example("crop-and-tint", side: 640) {
            $0.crop = .zero
            $0.tint.shadowsColor = 0
        },
        example("orientation", side: 640) { $0.orientation = EditVideoOrientation(degrees: 90, mirrored: true) },
        example("trim", side: 640) { $0.trimEnd = 5.98 },
        example("unedited", side: 640) {
            $0.trimStart = 0.01
            $0.tools = [.contrast: 0]
        },
    ] + [320, 847, 848, 1279, 1280, 1919, 1920].map { example("auto-\($0)", side: $0) }
      + EditVideoQuality.allCases.map { example("selected-\($0.rawValue)", side: 1920, quality: $0) }
}
