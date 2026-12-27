import Foundation
import TelegramRust

package struct VideoCaptionsChunks: Equatable {
    package static let length: Double = 30.0
    static let cutSearch: Double = 2.0
    static let overlap: Double = 1.5

    static let minimumLastLength: Double = 5.0

    package let duration: Double
    package let count: Int

    package init(duration: Double) {
        self.duration = max(0.0, duration)
        self.count = max(1, Int(((self.duration - VideoCaptionsChunks.minimumLastLength) / VideoCaptionsChunks.length).rounded(.up)))
    }

    package func index(at time: Double) -> Int {
        time.isFinite ? min(count - 1, max(0, Int(time / VideoCaptionsChunks.length))) : 0
    }

    package func boundary(_ index: Int) -> Double {
        if index <= 0 {
            return 0.0
        }
        if index >= self.count {
            return self.duration
        }
        return Double(index) * VideoCaptionsChunks.length
    }

    package func audioRange(_ index: Int) -> Range<Double> {
        let margin = VideoCaptionsChunks.cutSearch + VideoCaptionsChunks.overlap
        let lower = index <= 0 ? 0.0 : max(0.0, self.boundary(index) - margin)
        let upper = index >= self.count - 1 ? self.duration : min(self.duration, self.boundary(index + 1) + margin)
        return lower ..< max(lower, upper)
    }

    package static func cut(boundary: Double, samples: [Float], start: Double, sampleRate: Double = 16000.0) -> Double {
        func index(_ time: Double) -> Int { Int(max(0, min(Double(samples.count), (time - start) * sampleRate))) }
        let first = index(boundary - VideoCaptionsChunks.cutSearch - 1)
        let last = max(first, index(boundary + VideoCaptionsChunks.cutSearch + 1))
        let header = [boundary.bitPattern, start.bitPattern, sampleRate.bitPattern, UInt64(samples.count), UInt64(first)]
        var input = header.flatMap { [Float(bitPattern: UInt32(truncatingIfNeeded: $0)), Float(bitPattern: UInt32(truncatingIfNeeded: $0 >> 32))] }
        input += samples[first ..< last]
        var place = [boundary]
        _ = telegram_video_captions_cut(0, input, input.count * 4, &place, 8)
        return place[0]
    }

    package static func recognized(samples: [Float], start: Double, lowerCut: Double?, upperCut: Double?, sampleRate: Double = 16000.0) -> (samples: [Float], start: Double) {
        var lower = 0
        if let lowerCut {
            lower = min(samples.count, max(0, Int(((lowerCut - VideoCaptionsChunks.overlap - start) * sampleRate).rounded())))
        }
        var upper = samples.count
        if let upperCut {
            upper = min(samples.count, max(lower, Int(((upperCut + VideoCaptionsChunks.overlap - start) * sampleRate).rounded())))
        }
        return (Array(samples[lower ..< upper]), start + Double(lower) / sampleRate)
    }

    package static func kept(_ words: [CaptionWord], lowerCut: Double?, upperCut: Double?) -> [CaptionWord] {
        func halfSamples(_ seconds: Double) -> Double { (seconds * Double(VideoCaptionAudioWindow.timescale) * 2).rounded() }
        let lower = lowerCut.map(halfSamples) ?? -.infinity
        let upper = upperCut.map(halfSamples) ?? .infinity
        return words.filter { word in
            let middle = halfSamples((word.start + word.end) / 2)
            return lower <= middle && middle < upper
        }
    }
}
