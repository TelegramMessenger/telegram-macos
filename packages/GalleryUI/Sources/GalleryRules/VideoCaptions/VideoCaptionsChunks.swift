import Foundation
import TelegramRust

package struct VideoCaptionsChunks: Equatable {
    package static let length: Double = 30.0
    static let overlap: Double = 1.5

    package let duration: Double
    package let count: Int

    package init(duration: Double) {
        let out = Self.ask(0, [duration.bitPattern], [0, 1])
        self.duration = Double(bitPattern: out[0])
        self.count = Int(out[1])
    }

    private static func ask(_ question: UInt64, _ input: [UInt64], _ unanswered: [UInt64]) -> [UInt64] {
        var out = unanswered
        _ = telegram_video_captions_chunks(question, input, input.count * 8, &out, out.count * 8)
        return out
    }

    package func index(at time: Double) -> Int { Int(Self.ask(1, [duration.bitPattern, time.bitPattern], [0])[0]) }

    package func boundary(_ index: Int) -> Double {
        Double(bitPattern: Self.ask(2, [duration.bitPattern, UInt64(bitPattern: Int64(index))], [0])[0])
    }

    package func audioRange(_ index: Int) -> Range<Double> {
        let out = Self.ask(3, [duration.bitPattern, UInt64(bitPattern: Int64(index))], [0, 0])
        return Double(bitPattern: out[0]) ..< Double(bitPattern: out[1])
    }

    package static func cut(boundary: Double, samples: [Float], start: Double, sampleRate: Double = 16000.0) -> Double {
        let boundsInput: [UInt64] = [boundary.bitPattern, UInt64(samples.count), start.bitPattern, sampleRate.bitPattern]
        var bounds: [UInt64] = [0, 0]
        guard telegram_video_captions_chunks(5, boundsInput, 32, &bounds, 16) == TELEGRAM_RUST_DONE else { return boundary }
        let first = Int(bounds[0]), last = Int(bounds[1])
        var input = [Float]()
        input.reserveCapacity(8 + last - first)
        for word in [boundary.bitPattern, start.bitPattern, sampleRate.bitPattern, UInt64(first)] {
            input.append(Float(bitPattern: UInt32(truncatingIfNeeded: word)))
            input.append(Float(bitPattern: UInt32(truncatingIfNeeded: word >> 32)))
        }
        input.append(contentsOf: samples[first ..< last])
        var out: [UInt64] = [boundary.bitPattern]
        guard telegram_video_captions_cut(0, input, input.count * 4, &out, 8) == TELEGRAM_RUST_DONE else { return boundary }
        return Double(bitPattern: out[0])
    }

    private static func cuts(_ lower: Double?, _ upper: Double?) -> [UInt64] {
        [lower == nil ? 0 : 1, (lower ?? 0).bitPattern, upper == nil ? 0 : 1, (upper ?? 0).bitPattern]
    }

    package static func recognized(samples: [Float], start: Double, lowerCut: Double?, upperCut: Double?, sampleRate: Double = 16000.0) -> (samples: [Float], start: Double) {
        let input = [UInt64(samples.count), start.bitPattern] + cuts(lowerCut, upperCut) + [sampleRate.bitPattern]
        let out = ask(4, input, [0, UInt64(samples.count), start.bitPattern])
        return (Array(samples[Int(out[0]) ..< Int(out[1])]), Double(bitPattern: out[2]))
    }

    package static func kept(_ words: [CaptionWord], lowerCut: Double?, upperCut: Double?) -> [CaptionWord] {
        guard !words.isEmpty else { return [] }
        let input = cuts(lowerCut, upperCut) + words.flatMap { [$0.start.bitPattern, $0.end.bitPattern] }
        var mask = [UInt8](repeating: 0, count: words.count)
        guard telegram_video_captions_kept(0, input, input.count * 8, &mask, mask.count) == TELEGRAM_RUST_DONE else { return [] }
        return zip(words, mask).filter { $1 != 0 }.map(\.0)
    }
}
