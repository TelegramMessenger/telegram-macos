import Foundation

struct StoryAudioClip: Equatable {
    let sourceTime: Double
    let duration: Double
    let storyTime: Double
}

struct StoryAudioTiming: Codable {
    var start: Double
    var trim: ClosedRange<Double>
    var volume: Float = 1

    var selectedDuration: Double { trim.upperBound - trim.lowerBound }
    var playbackVolume: Float { volume.isFinite ? min(1.5, max(0, volume)) : 1 }

    func fitted(to duration: Double) -> Self? {
        let lower = min(duration, max(0, trim.lowerBound))
        let upper = min(duration, max(lower, trim.upperBound))
        guard start.isFinite, start >= 0, upper > lower else { return nil }
        return Self(start: start, trim: lower...upper, volume: volume)
    }

    func clip(in story: ClosedRange<Double>, sourceStart: Double) -> StoryAudioClip? {
        let from = max(story.lowerBound, start)
        let to = min(story.upperBound, start + selectedDuration)
        guard to > from else { return nil }
        return StoryAudioClip(sourceTime: sourceStart + trim.lowerBound + from - start, duration: to - from, storyTime: from - story.lowerBound)
    }
}

struct StoryWaveform {
    private let duration: Double
    private let sampleRate: Double
    private var peaks: [Int]

    init(duration: Double, sampleRate: Double = 8000, count: Int = 80) {
        self.duration = duration
        self.sampleRate = sampleRate
        self.peaks = [Int](repeating: 0, count: count)
    }

    var levels: [Double] {
        let peak = Double(max(1, peaks.max() ?? 1))
        return peaks.map { Double($0) / peak }
    }

    mutating func add(_ bytes: [UInt8], at time: Double) {
        guard time.isFinite else { return }
        for index in 0 ..< bytes.count / 2 {
            let value = Int16(bitPattern: UInt16(bytes[index * 2]) | UInt16(bytes[index * 2 + 1]) << 8)
            let position = max(0, min(1, (time + Double(index) / sampleRate) / duration))
            let bin = min(peaks.count - 1, Int(position * Double(peaks.count)))
            peaks[bin] = max(peaks[bin], abs(Int(value)))
        }
    }
}

struct StoryPhotoVideoSize: Equatable {
    static let framesPerSecond = 30

    let width: Int
    let height: Int

    static func frameCount(duration: Double) -> Int {
        max(1, Int((duration * Double(framesPerSecond)).rounded(.up)))
    }
}

extension StoryPhotoVideoSize {
    init(imageWidth: Int) {
        let width = max(18, imageWidth / 18 * 18)
        self.init(width: width, height: width * 16 / 9)
    }
}
