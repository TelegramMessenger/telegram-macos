#if compiler(>=6.4) && _endian(little)
import TelegramRust

@available(macOS 10.14.4, *)
enum LottiePixelStream {
    static func encode(_ pixels: Span<UInt32>) -> [UInt8] {
        guard pixels.count > 0 else { return [] }
        var raw: [UInt32] = []
        raw.reserveCapacity(pixels.count)
        for index in pixels.indices { raw.append(pixels[index]) }
        return telegram_sticker_encode_stream(0, raw, raw.count * 4).bytes ?? []
    }

    static func decode(_ stream: RawSpan, into pixels: inout MutableSpan<UInt32>) -> Bool {
        guard stream.byteCount > 0, pixels.count > 0 else { return false }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(stream.byteCount)
        for index in 0 ..< stream.byteCount { bytes.append(stream.load(fromByteOffset: index, as: UInt8.self)) }
        var out = [UInt32](repeating: 0, count: pixels.count)
        guard telegram_sticker_decode_stream(0, bytes, bytes.count, &out, out.count * 4) == TELEGRAM_RUST_DONE else { return false }
        for index in 0 ..< out.count { pixels[index] = out[index] }
        return true
    }
}
#endif
