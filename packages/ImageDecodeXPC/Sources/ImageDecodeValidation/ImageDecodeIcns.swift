import Foundation
import TelegramRust

public enum ImageDecodeIcns {
    public static func readsElements(of data: Data, _ body: (_ type: String, _ payload: Range<Int>) -> Bool) -> Bool {
        let input = Array(data)
        guard let raw = telegram_images_icns_elements(0, input, input.count).bytes, raw.count >= 8, (raw.count - 8) % 24 == 0 else { return false }
        let ok = ImageDecodeBytes.u64(raw, 0) != 0
        let base = data.startIndex
        var offset = 8
        while offset < raw.count {
            let type = String(decoding: raw[offset ..< offset + 4], as: UTF8.self)
            let lower = Int(ImageDecodeBytes.u64(raw, offset + 8))
            let upper = Int(ImageDecodeBytes.u64(raw, offset + 16))
            guard lower <= upper, upper <= data.count, body(type, base + lower ..< base + upper) else { return false }
            offset += 24
        }
        return ok
    }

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
