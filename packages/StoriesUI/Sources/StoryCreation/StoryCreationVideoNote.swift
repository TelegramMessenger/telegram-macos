import Foundation

package struct StoryCreationVideoNote {
    package typealias Placement = StoryNotePlacement
    package typealias Timing = StoryNoteTiming<StoryDualCameraVideo>

    let cache = FrameCache()
    package let file: StoryDraftFile
    package var timing: Timing

    package init(file: StoryDraftFile, timing: Timing) { (self.file, self.timing) = (file, timing) }
}
