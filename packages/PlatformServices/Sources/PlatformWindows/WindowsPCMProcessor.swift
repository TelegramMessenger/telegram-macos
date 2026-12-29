import Foundation
import PlatformServices
import TelegramRust

final class WindowsPCMProcessor {
    let format: PlatformPCMFormat
    private let id: UInt64?
    private var pullBytes: [UInt8] = []

    init(format: PlatformPCMFormat) {
        self.format = format
        let rate = UInt64(max(0, format.sampleRate))
        let channels = UInt64(max(0, format.channels))
        let input = (0 ..< 8).map { UInt8(truncatingIfNeeded: rate >> ($0 * 8)) } + (0 ..< 8).map { UInt8(truncatingIfNeeded: channels >> ($0 * 8)) }
        self.id = telegram_sound_speed_open(0, input, input.count).object
    }

    deinit {
        if let id { _ = loom_bridge_free(id) }
    }

    func reset() {
        guard let id else { return }
        var none: [UInt8] = []
        _ = telegram_sound_speed_reset(id, [], 0, &none, 0)
    }

    func render(into bytes: inout [UInt8], count: Int, speed: Double, gain: Float, source: PlatformPCMSource) {
        let bytesPerFrame = format.bytesPerFrame
        let clampedCount = max(0, min(count, bytes.count))
        let usableBytes = bytesPerFrame > 0 ? (clampedCount / bytesPerFrame) * bytesPerFrame : 0
        guard usableBytes > 0, let id else {
            for i in 0 ..< clampedCount { bytes[i] = 0 }
            return
        }
        let params: [UInt64] = [UInt64(usableBytes), speed.bitPattern, UInt64(gain.bitPattern)]
        var needed: UInt64 = 0
        guard telegram_sound_speed_input_len(id, params, 24, &needed, 8) == TELEGRAM_RUST_DONE else {
            for i in 0 ..< clampedCount { bytes[i] = 0 }
            return
        }
        let inputCount = Int(needed)
        if inputCount > 0 {
            if pullBytes.count < inputCount { pullBytes = [UInt8](repeating: 0, count: inputCount) }
            _ = source.render(into: &pullBytes, count: inputCount)
        }
        let isDone = telegram_sound_speed_render(id, pullBytes, inputCount, &bytes, usableBytes) == TELEGRAM_RUST_DONE
        for i in (isDone ? usableBytes : 0) ..< clampedCount { bytes[i] = 0 }
    }
}
