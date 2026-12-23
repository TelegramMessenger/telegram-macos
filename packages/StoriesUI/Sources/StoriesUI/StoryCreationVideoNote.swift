import Foundation

struct StoryCreationVideoNote {
    typealias Placement = StoryNotePlacement
    typealias Timing = StoryNoteTiming<StoryDualCameraVideo>

    let cache = FrameCache()
    let file: StoryDraftFile
    var timing: Timing
}
