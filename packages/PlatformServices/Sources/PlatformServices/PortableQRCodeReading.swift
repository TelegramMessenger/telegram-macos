import Foundation
import TelegramRust

final class PortableQRCodeReading: PlatformQRCodeReading {
    static let shared = PortableQRCodeReading()

    func codes(in image: PlatformImage) -> [PlatformQRCode] {
        var answer = QRCodeAnswer(Self.withPicture(of: image) { telegram_qr_codes($0, [], 0) }), codes: [PlatformQRCode] = []
        while let code = answer.code() { codes.append(code) }
        return codes
    }

    static func withPicture(of image: PlatformImage, _ ask: (UInt64) -> TelegramRustAnswer) -> TelegramRustAnswer? {
        guard let width = UInt32(exactly: image.width), let height = UInt32(exactly: image.height),
              let picture = telegram_qr_open(UInt64(height) << 32 | UInt64(width), [], 0).object else { return nil }
        defer { _ = loom_bridge_free(picture) }
        var none: [UInt8] = []
        image.pixels?.forEachRGBABatch { _ = telegram_qr_add(picture, $0, $0.count, &none, 0) }
        return ask(picture)
    }
}

struct QRCodeAnswer {
    private var rest: ArraySlice<UInt8>

    init(_ answer: TelegramRustAnswer?) { rest = (answer?.bytes ?? [])[...] }

    private mutating func part(_ length: UInt64) -> ArraySlice<UInt8>? {
        guard length <= UInt64(rest.count) else { return nil }
        defer { rest = rest.dropFirst(Int(length)) }
        return rest.prefix(Int(length))
    }

    mutating func number() -> UInt64? {
        part(8)?.reversed().reduce(0) { $0 << 8 | UInt64($1) }
    }

    private mutating func corner() -> CGPoint? {
        guard let x = number(), let y = number() else { return nil }
        return CGPoint(x: Double(bitPattern: x), y: Double(bitPattern: y))
    }

    mutating func code() -> PlatformQRCode? {
        guard let topLeft = corner(), let topRight = corner(), let bottomLeft = corner(), let bottomRight = corner(),
              let text = number().flatMap({ part($0) }), let bytes = number().flatMap({ part($0) }) else { return nil }
        return PlatformQRCode(text: String(decoding: text, as: UTF8.self), bytes: Data(bytes), topLeft: topLeft, topRight: topRight, bottomLeft: bottomLeft, bottomRight: bottomRight)
    }
}
