import Foundation
import TelegramRust

public final class CaptionResampler {
    public static let outputRate = 16_000

    public let inputRate: Int
    private let id: UInt64

    public init?(inputRate: Int) {
        guard let id = telegram_sound_captions_open(UInt64(clamping: inputRate), [], 0).object else { return nil }
        (self.inputRate, self.id) = (inputRate, id)
    }

    deinit { _ = loom_bridge_free(id) }

    public func process(int16 data: Data) -> [Float] {
        let last = data.count / 2 * Self.outputRate / inputRate + 1
        var output = [Float](repeating: 0, count: last + 1)
        guard telegram_sound_captions_convert(id, [UInt8](data), data.count, &output, output.count * 4) == TELEGRAM_RUST_DONE else { return [] }
        output.removeLast(output.count - Int(output[last].bitPattern))
        return output
    }
}
