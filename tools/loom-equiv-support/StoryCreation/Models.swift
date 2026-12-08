import Foundation

class CreationInputs {
    var mode = "camera"
    var section = 0
    var cameraReady = false
    var requestingCamera = false
    var recording = false
    var recordingLocked = false
    var videoMode = false
    var recordingHint = StoryCaptureHoldHint.zoom
    var collage: [Int]?
    var collageTiles: [Int] = []
    var source: Source?
    var storyPeriod = 24
    var linkURL: String?
    var enhanceVisible = false

    struct Source { var collage: [Int]? }
    struct Capabilities { var alternateDeviceID: String? }
    struct Adjustments {
        var muted: Bool?
        var colors: StoryCreationColorSettings?
        var enhance: CGFloat = 0
    }

    var showAdjustment: Bool { mode == "adjustments" }
    var collageReady: Bool { collage?.count == collageTiles.count }
    let cameraCapabilities = Capabilities(alternateDeviceID: "second")
    let adjustments = Adjustments()
    let capture: Int? = nil
    let noteCamera: Int? = nil
    let busy = false
    let capturePending = false
    let recordingClockLabel = "00:02"
    let canStartCameraCapture = true
    let shutterProgress = 0.25
    let switchingCamera = false
    let dualReady = false
    let canChooseMedia = true
    let collageTilePlaying = false
    let isPlayingVideoOrAudio = false
    let captionHeight = 37
    let soundtrack: (title: String, volume: Double)? = nil
    let editingSoundtrack = false
    let clips: [Int] = []
    let clipIndex = 0
    let tintBand = StoryCreationColorSettings.TintBand.shadows
}
