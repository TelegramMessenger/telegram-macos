import Foundation
import TelegramRust

public enum ImageDecodeIcns {
    public static func representation(in data: Data, pixels: Int) -> Data? {
        let input = Array(data)
        var output = [UInt8](repeating: 0, count: 16)
        guard telegram_images_icns_representation(UInt64(max(0, pixels)), input, input.count, &output, output.count) == TELEGRAM_RUST_DONE else { return nil }
        let lower = Int(ImageDecodeBytes.u64(output, 0))
        let upper = Int(ImageDecodeBytes.u64(output, 8))
        guard lower <= upper, upper <= data.count else { return nil }
        let base = data.startIndex
        return data.subdata(in: base + lower ..< base + upper)
    }
}
