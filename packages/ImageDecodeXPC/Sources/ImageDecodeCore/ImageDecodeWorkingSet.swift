import Foundation
import TelegramRust

public final class ImageDecodeWorkingSet {
    public enum Failure: Error {
        case limit
        case busy
    }

    public static let maximumBytes = 512 * 1024 * 1024
    public static let sharedBudget = ImageDecodeOutputBudget(maximumBytes: maximumBytes)
    private let budget: ImageDecodeOutputBudget
    private let maximumBytes: Int
    public private(set) var bytes = 0
    public var remainingBytes: Int { maximumBytes - bytes }

    public init(budget: ImageDecodeOutputBudget? = nil, maximumBytes: Int = ImageDecodeWorkingSet.maximumBytes) {
        self.budget = budget ?? Self.sharedBudget
        self.maximumBytes = maximumBytes
    }

    deinit {
        if bytes != 0 { budget.releaseBytes(bytes) }
    }

    public func reserve(_ additionalBytes: Int) throws {
        guard additionalBytes >= 0, additionalBytes <= maximumBytes - bytes else { throw Failure.limit }
        if additionalBytes == 0 { return }
        guard budget.reserveBytes(additionalBytes) else { throw Failure.busy }
        bytes += additionalBytes
    }

    public static func hasRasterHeader(_ data: Data) -> Bool {
        return data.starts(with: [0x49, 0x49, 0x2a, 0x00]) || data.starts(with: [0x4d, 0x4d, 0x00, 0x2a]) || data.starts(with: [0x42, 0x4d])
    }

    public static func parserBytes(inputBytes: Int, type: String?) -> Int {
        return type == "public.tiff" || type == "com.microsoft.bmp" ? 65536 : inputBytes * 8 + 65536
    }

    public static func supportsImageIOSubsampling(type: String?) -> Bool {
        return type == "public.jpeg" || type == "public.heic" || type == "public.heif"
    }

    public static func raster(width: Int, height: Int, maximum: Int = 0, thumbnail: Bool = false, webP: Bool = false, bitsPerComponent: Int = 8, type: String? = nil) -> (bytes: Int, factor: Int) {
        let subsample = thumbnail && supportsImageIOSubsampling(type: type)
        var fields = SIMD8<Int64>(Int64(width), Int64(height), Int64(maximum), Int64(bitsPerComponent), subsample ? 1 : 0, webP ? 1 : 0, 0, 0)
        var result = SIMD2<Int64>()
        guard telegram_image_wire_decode_reply(3, &fields, 48, &result, 16) == TELEGRAM_RUST_DONE else { return (maximumBytes + 1, 1) }
        return (Int(result.x), Int(result.y))
    }

    public static func svgParserBytes(inputBytes: Int) -> Int {
        return max(1024 * 1024, inputBytes * 64)
    }
}
