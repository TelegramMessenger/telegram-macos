import Foundation

struct StoryCreationAudioTrack {
    typealias Timing = StoryAudioTiming

    let file: StoryDraftFile
    let title: String
    let duration: Double
    let sourceStart: Double
    var timing: Timing

    var selectedDuration: Double { timing.selectedDuration }
    var volume: Float { timing.playbackVolume }

    mutating func restore(_ stored: Timing) {
        if let fitted = stored.fitted(to: duration) {
            timing = fitted
        }
    }
}
