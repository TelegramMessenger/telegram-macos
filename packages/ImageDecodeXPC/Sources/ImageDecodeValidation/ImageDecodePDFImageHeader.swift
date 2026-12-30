import Foundation
import TelegramRust

public struct ImageDecodePDFImageHeader: Equatable {
    public let width: Int
    public let height: Int
    public let bitsPerComponent: Int

    public init?(_ data: Data) {
        let input = Array(data)
        var output = [UInt8](repeating: 0, count: 24)
        guard telegram_images_pdf_image_header(0, input, input.count, &output, output.count) == TELEGRAM_RUST_DONE else { return nil }
        width = ImageDecodeBytes.i64(output, 0)
        height = ImageDecodeBytes.i64(output, 8)
        bitsPerComponent = ImageDecodeBytes.i64(output, 16)
    }
}

public enum ImageDecodeBytes {
    static func u64(_ bytes: [UInt8], _ offset: Int) -> UInt64 {
        var value: UInt64 = 0
        for index in 0 ..< 8 { value |= UInt64(bytes[offset + index]) << (index * 8) }
        return value
    }

    public static func i64(_ bytes: [UInt8], _ offset: Int) -> Int {
        Int(Int64(bitPattern: u64(bytes, offset)))
    }
}
