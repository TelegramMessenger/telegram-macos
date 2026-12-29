import Foundation
import TelegramRust

public enum LiveCaptionsXPCInterface {
    public static let maximumModelBytes = 256 * 1024 * 1024
    public static let maximumVoiceDetectorBytes = 16 * 1024 * 1024
    public static let maximumStreams = 8
    public static let maximumThreads: Int32 = 8
    public static let maximumAppendSamples = 16_000
    public static let maximumLanguagesLength = 256

    public static func encode(_ samples: [Float]) -> Data {
        guard !samples.isEmpty else { return Data() }
        var bytes = [UInt8](repeating: 0, count: samples.count * 4)
        _ = telegram_caption_wire_encode_samples(0, samples, bytes.count, &bytes, bytes.count)
        return Data(bytes)
    }

    public static func decode(_ data: Data) -> [Float]? {
        guard data.count % 4 == 0, data.count / 4 <= maximumAppendSamples else { return nil }
        guard !data.isEmpty else { return [] }
        var samples = [Float](repeating: 0, count: data.count / 4)
        guard telegram_caption_wire_decode_samples(0, [UInt8](data), data.count, &samples, data.count) == TELEGRAM_RUST_DONE else { return nil }
        return samples
    }
}
