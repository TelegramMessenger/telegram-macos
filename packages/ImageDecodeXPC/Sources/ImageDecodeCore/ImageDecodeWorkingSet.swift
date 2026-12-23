import Foundation

public final class ImageDecodeWorkingSet {
    public enum Failure: Error {
        case limit
        case busy
    }

    public static let maximumBytes = 512 * 1024 * 1024
    private static let sharedBudget = ImageDecodeOutputBudget(maximumBytes: maximumBytes)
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

    public static func rasterBytes(width: Int, height: Int, webP: Bool, bitsPerComponent: Int = 8) -> Int {
        return width * height * (webP ? 40 : max(8, ((bitsPerComponent + 7) / 8) * 8))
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

    public static func imageIOBytes(width: Int, height: Int, maximum: Int, thumbnail: Bool, bitsPerComponent: Int, type: String? = nil) -> Int {
        guard thumbnail, maximum < max(width, height), supportsImageIOSubsampling(type: type) else {
            return rasterBytes(width: width, height: height, webP: false, bitsPerComponent: bitsPerComponent)
        }
        let factor = subsampleFactor(width: width, height: height, maximum: maximum)
        if factor > 1 {
            return rasterBytes(width: (width + factor - 1) / factor, height: (height + factor - 1) / factor, webP: false, bitsPerComponent: bitsPerComponent)
        }
        return rasterBytes(width: width, height: height, webP: false, bitsPerComponent: bitsPerComponent)
    }

    public static func subsampleFactor(width: Int, height: Int, maximum: Int) -> Int {
        return [8, 4, 2].first { max(width, height) / $0 >= maximum } ?? 1
    }

    public static func svgParserBytes(inputBytes: Int) -> Int {
        return max(1024 * 1024, inputBytes * 64)
    }
}
