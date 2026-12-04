import LoomCore
import LoomTelegram
@testable import StoryCreationFixture

func storyCreationExamples() -> [ScreenExample] {
    let services: [String: Value] = ["motion.reduced": true, "videoTrim.state": .null]
    func example(_ name: String, _ configure: (CreationSample) -> Void) -> ScreenExample {
        let sample = CreationSample()
        configure(sample)
        var functions = services
        functions["storyCreation.state"] = sample.record()
        return ScreenExample(name: name, functions: functions)
    }
    var examples = [ScreenExample(name: "before-session", functions: services) { _ in
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("storyCreation.state") { _, _, _ in {} }
        return libraries
    }]
    for status in ["initial", "opening", "denied", "missing"] {
        examples.append(example("camera-" + status) { $0.setCamera(status) })
    }
    examples.append(example("dual-camera-video") {
        $0.cameraReady = true
        $0.videoMode = true
    })
    for (name, hint) in [("zoom", StoryCaptureHoldHint.zoom), ("lock", .lock), ("release", .releaseToLock), ("flip", .flip)] {
        examples.append(example("recording-" + name) {
            $0.videoMode = true
            $0.recording = true
            $0.recordingHint = hint
        })
    }
    examples.append(example("hands-free") {
        $0.recording = true
        $0.recordingLocked = true
    })
    for count in [0, 1, 2, 4] {
        examples.append(example("collage-\(count)") {
            $0.mode = "collage"
            $0.collage = [0, 1, 2, 3]
            $0.collageTiles = Array(0..<count)
        })
    }
    examples.append(example("collage-edit") {
        $0.mode = "collageEdit"
        $0.collage = [0, 1]
    })
    for (index, hours) in [6, 12, 24, 48].enumerated() {
        examples.append(example("editor-\(hours)") {
            $0.mode = "editor"
            $0.storyPeriod = hours
            $0.source = .init(collage: index == 0 ? nil : [0, 1])
            $0.linkURL = [nil, "", "https://example.org", nil][index]
            $0.enhance([0, -0.01, 0.42, 1][index])
        })
    }
    for section in [0, 1] {
        examples.append(example("adjustments-\(section)") {
            $0.mode = "adjustments"
            $0.section = section
        })
    }
    return examples
}
