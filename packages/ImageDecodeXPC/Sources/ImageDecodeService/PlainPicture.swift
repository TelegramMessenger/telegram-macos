import Foundation
import ImageDecodeValidation
import TelegramRust

struct PlainPicture {
    let type: String
    let width: Int
    let height: Int
    private let bytes: [UInt8]

    enum Kind: UInt8 {
        case other, netpbm, radiance, icns, ico, bitmap, photoshop, pdf, tiff, heif
    }

    static func kind(_ data: Data) -> Kind? {
        let prefix = Array(data.prefix(12))
        var kind: UInt8 = 0
        guard telegram_plain_picture_header(1, prefix, prefix.count, &kind, 1) == TELEGRAM_RUST_DONE else { return nil }
        return Kind(rawValue: kind)
    }

    init?(_ data: Data) {
        let bytes = [UInt8](data)
        var info = [UInt8](repeating: 0, count: 24)
        guard telegram_plain_picture_probe(0, bytes, bytes.count, &info, info.count) == TELEGRAM_RUST_DONE else { return nil }
        let kind = ImageDecodeBytes.i64(info, 0)
        guard kind == 1 || kind == 2 else { return nil }
        type = kind == 1 ? "public.pbm" : "public.radiance"
        width = ImageDecodeBytes.i64(info, 8)
        height = ImageDecodeBytes.i64(info, 16)
        self.bytes = bytes
    }

    func neededBytes(width: Int, height: Int) -> Int? {
        guard let sides = Self.sides(width, height) else { return nil }
        var value = [UInt8](repeating: 0, count: 8)
        guard telegram_plain_picture_needed(sides, bytes, bytes.count, &value, value.count) == TELEGRAM_RUST_DONE else { return nil }
        return ImageDecodeBytes.i64(value, 0)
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
}
