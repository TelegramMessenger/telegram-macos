import Foundation
import TelegramRust

package struct VideoCaptionAudioWindow {
    package static let timescale: Int32 = 16000
    package let range: Range<Double>
    package let origin: Double
    package let sampleRange: Range<Int>

    package var seekSeconds: Double? {
        range.lowerBound > 0.2 ? range.lowerBound - 0.2 : nil
    }

    package init?(_ range: Range<Double>, origin: Double? = nil) {
        let start = origin ?? range.lowerBound
        guard start >= 0, range.lowerBound >= start, !range.isEmpty, range.upperBound - start <= 91 else { return nil }
        let first = Int(((range.lowerBound - start) * Double(Self.timescale)).rounded())
        let end = Int(((range.upperBound - start) * Double(Self.timescale)).rounded())
        guard first < end else { return nil }
        self.range = range
        self.origin = start
        self.sampleRange = first ..< end
    }

    package func segment(start: Double, end: Double) -> Self? {
        guard start <= end, end > range.lowerBound, start < range.upperBound else { return nil }
        return Self(max(range.lowerBound, start - 1) ..< min(range.upperBound, end + 1), origin: origin)
    }
}

private final class CaptionMixerHandle {
    let id: UInt64

    init?(_ id: UInt64?) {
        guard let id else { return nil }
        self.id = id
    }

    deinit { _ = loom_bridge_free(id) }
}

package struct VideoCaptionPCM {
    private var handle: CaptionMixerHandle?

    package init(window: VideoCaptionAudioWindow? = nil) {
        let input = window.map { captionBytes([$0.range.lowerBound.bitPattern, $0.range.upperBound.bitPattern, $0.origin.bitPattern]) } ?? []
        handle = CaptionMixerHandle(telegram_video_captions_mixer_open(0, input, input.count).object)
    }

    package mutating func mix(_ data: Data, channels: Int, sampleCount: Int, sampleRate: Int, pts: Double, start: Double, into samples: inout [Float]) -> Bool {
        if !isKnownUniquelyReferenced(&handle), let id = handle?.id {
            handle = CaptionMixerHandle(telegram_video_captions_mixer_open(id, [], 0).object)
        }
        guard let id = handle?.id else { return false }
        var input = captionBytes([UInt64(truncatingIfNeeded: channels), UInt64(truncatingIfNeeded: sampleCount), UInt64(truncatingIfNeeded: sampleRate), pts.bitPattern, start.bitPattern, UInt64(samples.count)])
        input.append(contentsOf: data)
        var heard = [Float](repeating: 0, count: 16 + min(max(0, sampleCount), 262144) * 2)
        let length = heard.count * 4
        guard telegram_video_captions_mix(id, input, input.count, &heard, length) == TELEGRAM_RUST_DONE else { return false }
        let first = Int(heard[0].bitPattern)
        let count = Int(heard[1].bitPattern)
        samples.replaceSubrange(first ..< first + count, with: heard[2 ..< 2 + count])
        return true
    }
}

func captionBytes(_ words: [UInt64]) -> [UInt8] {
    words.flatMap { word in (0 ..< 8).map { UInt8(truncatingIfNeeded: word >> ($0 * 8)) } }
}
