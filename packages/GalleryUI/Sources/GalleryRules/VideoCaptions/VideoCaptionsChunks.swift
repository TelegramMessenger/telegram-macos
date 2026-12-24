import Foundation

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
        guard time.isFinite else {
            return 0
        }
        return min(self.count - 1, max(0, Int(time / VideoCaptionsChunks.length)))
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
        let window = Int(0.1 * sampleRate)
        let step = Int(0.01 * sampleRate)
        let first = max(0, Int(((boundary - VideoCaptionsChunks.cutSearch - start) * sampleRate).rounded()))
        let last = min(samples.count, Int(((boundary + VideoCaptionsChunks.cutSearch - start) * sampleRate).rounded()))
        if last - first < window {
            return boundary
        }
        var bestEnergy = Float.greatestFiniteMagnitude
        var bestMiddle = boundary
        do {
            var position = first
            while position + window <= last {
                var energy: Float = 0.0
                for index in position ..< (position + window) {
                    energy += samples[index] * samples[index]
                }
                let middle = start + (Double(position) + Double(window) / 2.0) / sampleRate

                if energy < bestEnergy || (energy == bestEnergy && abs(middle - boundary) < abs(bestMiddle - boundary)) {
                    bestEnergy = energy
                    bestMiddle = middle
                }
                position += step
            }
        }
        return bestMiddle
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
