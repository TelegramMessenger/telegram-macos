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
        let input: [UInt64] = [range.lowerBound.bitPattern, range.upperBound.bitPattern, origin == nil ? 0 : 1, (origin ?? 0).bitPattern]
        var out = [UInt64](repeating: 0, count: 5)
        guard telegram_video_captions_window(0, input, input.count * 8, &out, out.count * 8) == TELEGRAM_RUST_DONE else { return nil }
        self.range = Double(bitPattern: out[0]) ..< Double(bitPattern: out[1])
        self.origin = Double(bitPattern: out[2])
        self.sampleRange = Int(out[3]) ..< Int(out[4])
    }

    package func segment(start: Double, end: Double) -> Self? {
        let input: [UInt64] = [range.lowerBound.bitPattern, range.upperBound.bitPattern, origin.bitPattern, start.bitPattern, end.bitPattern]
        var out = [UInt64](repeating: 0, count: 5)
        guard telegram_video_captions_window(1, input, input.count * 8, &out, out.count * 8) == TELEGRAM_RUST_DONE else { return nil }
        return Self(Double(bitPattern: out[0]) ..< Double(bitPattern: out[1]), origin: Double(bitPattern: out[2]))
    }
}

package struct VideoCaptionPCM {
    private final class Handle {
        let id: UInt64
        init(_ id: UInt64) { self.id = id }
        deinit { _ = loom_bridge_free(id) }
        func clone() -> Handle? {
            let none: [UInt8] = []
            return telegram_video_captions_pcm_open(id, none, 0).object.map(Handle.init)
        }
    }

    private var handle: Handle?
    private var buffer: [UInt8] = []
    private var scratch: [Float] = []

    package init(window: VideoCaptionAudioWindow? = nil) {
        let input: [UInt64] = [
            window == nil ? 0 : 1,
            (window?.range.lowerBound ?? 0).bitPattern,
            (window?.range.upperBound ?? 0).bitPattern,
            (window?.origin ?? 0).bitPattern,
        ]
        handle = telegram_video_captions_pcm_open(0, input, input.count * 8).object.map(Handle.init)
    }

    package mutating func mix(_ data: Data, channels: Int, sampleCount: Int, sampleRate: Int, pts: Double, start: Double, into samples: inout [Float]) -> Bool {
        guard channels >= 0, sampleCount > 0, sampleRate >= 8000 else { return false }
        if !isKnownUniquelyReferenced(&handle), let cloned = handle?.clone() { handle = cloned }
        guard let id = handle?.id else { return false }
        buffer.removeAll(keepingCapacity: true)
        buffer.reserveCapacity(48 + data.count)
        for word in [UInt64(channels), UInt64(sampleCount), UInt64(sampleRate), pts.bitPattern, start.bitPattern, UInt64(samples.count)] {
            for shift in 0 ..< 8 { buffer.append(UInt8(truncatingIfNeeded: word >> (shift * 8))) }
        }
        buffer.append(contentsOf: data)
        let estimate = min(samples.count, (sampleCount * 16000 + sampleRate - 1) / sampleRate + 4) + 2
        if scratch.count < estimate { scratch = [Float](repeating: 0, count: estimate) }
        guard telegram_video_captions_pcm_mix(id, buffer, buffer.count, &scratch, estimate * 4) == TELEGRAM_RUST_DONE else { return false }
        let startAt = Int(scratch[0].bitPattern), written = Int(scratch[1].bitPattern)
        for offset in 0 ..< written { samples[startAt + offset] = scratch[2 + offset] }
        return true
    }
}
