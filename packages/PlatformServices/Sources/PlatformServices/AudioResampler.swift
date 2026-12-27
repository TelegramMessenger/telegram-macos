import Foundation
import TelegramRust

package struct AudioResampler {
    private final class Handle {
        let id: UInt64
        init(_ id: UInt64) { self.id = id }
        deinit { _ = loom_bridge_free(id) }
    }

    private var handle: Handle?

    package init(from inputRate: Int, to outputRate: Int) {
        guard inputRate != outputRate, let input = UInt32(exactly: inputRate), let output = UInt32(exactly: outputRate) else { return }
        var args = SIMD2<UInt32>(input, output)
        if let id = telegram_media_mix_resample_open(0, &args, 8).object {
            handle = Handle(id)
        }
    }

    private mutating func uniqueID() -> UInt64? {
        guard let currentID = handle?.id else { return nil }
        if !isKnownUniquelyReferenced(&handle) {
            var empty: UInt8 = 0
            guard let copy = telegram_media_mix_resample_open(currentID, &empty, 0).object else { return nil }
            handle = Handle(copy)
            return copy
        }
        return currentID
    }

    private func drain(_ id: UInt64, count: UInt64, into output: inout [SIMD2<Float>]) {
        guard count > 0, let total = Int(exactly: count) else { return }
        var chunk = [SIMD2<Float>](repeating: .zero, count: total)
        var empty: UInt8 = 0
        if telegram_media_mix_resample_read(id, &empty, 0, &chunk, total * 8) == TELEGRAM_RUST_DONE {
            output += chunk
        }
    }

    package mutating func write(_ frames: [SIMD2<Float>], into output: inout [SIMD2<Float>]) {
        guard !frames.isEmpty else { return }
        guard let id = uniqueID() else { return output += frames }
        var produced: UInt64 = 0
        if telegram_media_mix_resample_write(id, frames, frames.count * 8, &produced, 8) == TELEGRAM_RUST_DONE {
            drain(id, count: produced, into: &output)
        }
    }

    mutating func finish(into output: inout [SIMD2<Float>]) {
        guard let id = uniqueID() else { return }
        var empty: UInt8 = 0
        var produced: UInt64 = 0
        if telegram_media_mix_resample_finish(id, &empty, 0, &produced, 8) == TELEGRAM_RUST_DONE {
            drain(id, count: produced, into: &output)
        }
    }
}
