import Foundation
import TelegramRust

package struct StoryAudioClip: Equatable {
    package let sourceTime: Double
    package let duration: Double
    package let storyTime: Double
}

package struct StoryAudioTiming: Codable {
    package var start: Double
    package var trim: ClosedRange<Double>
    package var volume: Float = 1

    package init(start: Double, trim: ClosedRange<Double>, volume: Float = 1) { (self.start, self.trim, self.volume) = (start, trim, volume) }

    package var selectedDuration: Double { trim.upperBound - trim.lowerBound }
    package var playbackVolume: Float { volume.isFinite ? min(1.5, max(0, volume)) : 1 }
    package func trackTime(at time: Double) -> Double { trim.nearest(time - start + trim.lowerBound) }

    package func fitted(to duration: Double) -> Self? {
        let lower = min(duration, max(0, trim.lowerBound))
        let upper = min(duration, max(lower, trim.upperBound))
        guard start.isFinite, start >= 0, upper > lower else { return nil }
        return Self(start: start, trim: lower...upper, volume: volume)
    }

    package func clip(in story: ClosedRange<Double>, sourceStart: Double) -> StoryAudioClip? {
        let from = max(story.lowerBound, start)
        let to = min(story.upperBound, start + selectedDuration)
        guard to > from else { return nil }
        return StoryAudioClip(sourceTime: sourceStart + trim.lowerBound + from - start, duration: to - from, storyTime: from - story.lowerBound)
    }
}

package struct StoryWaveform {
    private let duration: Double, sampleRate: Double
    private var peaks: [UInt16]

    package init(duration: Double, sampleRate: Double = 8000, count: Int = 80) {
        (self.duration, self.sampleRate, peaks) = (duration, sampleRate, [UInt16](repeating: 0, count: count))
    }

    package var levels: [Double] {
        let peak = Double(max(1, peaks.max() ?? 1))
        return peaks.map { Double($0) / peak }
    }

    package mutating func add(_ bytes: [UInt8], at time: Double) {
        guard time.isFinite, !peaks.isEmpty, bytes.count >= 2 else { return }
        var input = [UInt8]()
        for value in [duration, sampleRate, time] { input.append(littleEndian: value.bitPattern) }
        for peak in peaks { input.append(littleEndian: peak) }
        input.append(contentsOf: bytes)
        var next = [UInt16](repeating: 0, count: peaks.count)
        if telegram_story_waveform_add(0, input, input.count, &next, next.count * 2) == TELEGRAM_RUST_DONE { peaks = next }
    }
}

package struct StoryPhotoVideoSize: Equatable {
    package static let framesPerSecond = 30

    package let width: Int, height: Int
}

extension StoryPhotoVideoSize {
    package init(imageWidth: Int) {
        let width = max(18, imageWidth / 18 * 18)
        self.init(width: width, height: width * 16 / 9)
    }
}
