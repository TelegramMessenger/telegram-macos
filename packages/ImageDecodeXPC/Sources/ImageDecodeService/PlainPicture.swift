import Foundation
import TelegramRust

struct PlainPicture {
    let type: String
    let width: Int
    let height: Int
    private let bytes: [UInt8]

    static func matches(_ data: Data) -> Bool {
        let prefix = Array(data.prefix(12))
        var kind: [UInt8] = [0]
        return telegram_plain_picture_header(0, prefix, prefix.count, &kind, kind.count) == TELEGRAM_RUST_DONE
    }

    init?(_ data: Data) {
        let bytes = [UInt8](data)
        var info = [UInt8](repeating: 0, count: 24)
        guard telegram_plain_picture_probe(0, bytes, bytes.count, &info, info.count) == TELEGRAM_RUST_DONE else { return nil }
        let kind = Self.number(info, 0)
        guard kind == 1 || kind == 2,
              let width = Int(exactly: Self.number(info, 8)),
              let height = Int(exactly: Self.number(info, 16)) else { return nil }
        type = kind == 1 ? "public.pbm" : "public.radiance"
        self.width = width
        self.height = height
        self.bytes = bytes
    }

    func neededBytes(width: Int, height: Int) -> Int? {
        guard let sides = Self.sides(width, height) else { return nil }
        var value = [UInt8](repeating: 0, count: 8)
        guard telegram_plain_picture_needed(sides, bytes, bytes.count, &value, value.count) == TELEGRAM_RUST_DONE else { return nil }
        return Int(exactly: Self.number(value, 0))
    }

    func premultipliedBGRA(width: Int, height: Int) -> [UInt8]? {
        guard let sides = Self.sides(width, height) else { return nil }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard telegram_plain_picture_decode(sides, bytes, bytes.count, &pixels, pixels.count) == TELEGRAM_RUST_DONE else { return nil }
        return pixels
    }

    private static func sides(_ width: Int, _ height: Int) -> UInt64? {
        guard (1 ... 8192).contains(width), (1 ... 8192).contains(height) else { return nil }
        return UInt64(UInt32(height)) << 32 | UInt64(UInt32(width))
    }

    private static func number(_ bytes: [UInt8], _ offset: Int) -> UInt64 {
        bytes[offset ..< offset + 8].reversed().reduce(0) { $0 << 8 | UInt64($1) }
    }
}
