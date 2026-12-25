import Foundation

package struct StoryCreationAudioTrack {
    package typealias Timing = StoryAudioTiming

    package let file: StoryDraftFile
    package let title: String
    package let duration: Double
    package let sourceStart: Double
    package var timing: Timing

    package var selectedDuration: Double { timing.selectedDuration }
    package var volume: Float { timing.playbackVolume }

    package mutating func restore(_ stored: Timing) {
        if let fitted = stored.fitted(to: duration) {
            timing = fitted
        }
    }
}
