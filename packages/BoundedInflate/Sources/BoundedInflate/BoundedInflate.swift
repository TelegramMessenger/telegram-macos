import Foundation
import TelegramRust

public enum BoundedInflate {
    public enum Format {
        case automatic
        case gzip
        case zlib
        case raw
    }

    public static let maximumInputSize = 16 * 1024 * 1024
    public static let maximumOutputSize = 32 * 1024 * 1024
    private static let maximumEncodedLimit = (UInt64(1) << 60) - 1

    public static func decompress(_ data: Data, format: Format = .automatic, maximumOutputSize limit: Int) -> Data? {
        guard !data.isEmpty, data.count <= maximumInputSize, limit >= 0, limit <= maximumOutputSize else {
            return nil
        }
        return decompress(Array(data), in: 0 ..< data.count, format: format, maximumOutputSize: limit).map { Data($0) }
    }

    public static func decompress(_ bytes: [UInt8], in range: Range<Int>, format: Format = .automatic, maximumOutputSize limit: Int, allowsTrailingBytes: Bool = false, keepsPartialOutput: Bool = false) -> [UInt8]? {
        guard !range.isEmpty, range.lowerBound >= 0, range.upperBound <= bytes.count, limit >= 0 else { return nil }
        let formatCode: UInt64
        switch format {
        case .automatic: formatCode = 0
        case .gzip: formatCode = 1
        case .zlib: formatCode = 2
        case .raw: formatCode = 3
        }
        let options = formatCode | (allowsTrailingBytes ? 4 : 0) | (keepsPartialOutput ? 8 : 0) | (min(UInt64(limit), maximumEncodedLimit) << 4)
        let input = range.lowerBound == 0 && range.upperBound == bytes.count ? bytes : Array(bytes[range])
        return telegram_inflate(options, input, input.count).bytes
    }

    public static func crc32<Bytes: RandomAccessCollection>(_ bytes: Bytes, in range: Range<Int>) -> UInt32 where Bytes.Element == UInt8, Bytes.Index == Int {
        precondition(range.lowerBound >= bytes.startIndex && range.upperBound <= bytes.endIndex)
        return crc32Bytes(Array(bytes[range]))
    }

    public static func crc32(_ data: Data) -> UInt32 {
        crc32Bytes(Array(data))
    }

    private static func crc32Bytes(_ bytes: [UInt8]) -> UInt32 {
        var out: [UInt8] = [0, 0, 0, 0]
        guard telegram_zip_crc32(0, bytes, bytes.count, &out, 4) == TELEGRAM_RUST_DONE else { return 0 }
        return UInt32(out[0]) | UInt32(out[1]) << 8 | UInt32(out[2]) << 16 | UInt32(out[3]) << 24
    }
}
