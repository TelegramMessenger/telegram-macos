import Foundation

public struct ImageDecodeFileHeader: Equatable {
    public enum Kind: String {
        case jpeg = "public.jpeg"
        case png = "public.png"
        case gif = "com.compuserve.gif"
        case webP = "org.webmproject.webp"
    }

    public let kind: Kind
    public private(set) var width = 0
    public private(set) var height = 0
    public private(set) var orientation = 1
    public private(set) var hasAlpha = false
    public private(set) var isAnimated = false
    public private(set) var frameDurations: [Double] = []
    public private(set) var largestFrameBytes = 0
    public private(set) var end = Int.max
    private var exifBlocks: [Int] = [], profileBlocks: [Int] = []

    public init?(_ data: Data) {
        var bytes = ImageHeaderBytes(data)
        guard let start = bytes.integer(4), let next = bytes.integer(4), next != 0x6674_7970 else { return nil }
        if start >> 8 == 0xffd8ff {
            self.init(jpeg: ImageHeaderBytes(data))
        } else if start == 0x8950_4e47, next == 0x0d0a_1a0a {
            self.init(png: bytes)
        } else if start == 0x4749_4638, next >> 16 == 0x3961 || next >> 16 == 0x3761 {
            self.init(gif: ImageHeaderBytes(data))
        } else if start == 0x5249_4646, bytes.integer(4) == 0x5745_4250 {
            let end = Int(UInt32(next).byteSwapped) + 8
            self.init(webP: ImageHeaderBytes(data.prefix(end)))
            self.end = end
        } else { return nil }
        guard ImageDecodeLimits.validSource(width: width, height: height) else { return nil }
    }

    public func hideBlocks(in bytes: inout [UInt8], exceptFirstEXIF: Bool) {
        for offset in exifBlocks.dropFirst(exceptFirstEXIF ? 1 : 0) + profileBlocks { bytes[offset] = 0 }
        bytes.removeLast(max(0, bytes.count - end))
    }

    private init?(jpeg data: ImageHeaderBytes) {
        kind = .jpeg
        var bytes = data
        guard bytes.skip(2) else { return nil }
        while let marker = bytes.jpegMarker() {
            if marker == 0xda { return }
            guard marker != 0x01, !(0xd0 ... 0xd9).contains(marker), let length = bytes.integer(2), var segment = bytes.slice(length - 2) else { return nil }
            let start = segment.position
            if (0xc0 ... 0xc2).contains(marker) {
                guard width == 0, segment.skip(1), let height = segment.integer(2), let width = segment.integer(2) else { return nil }
                (self.width, self.height) = (width, height)
            } else if marker == 0xe1, segment.integer(4) == 0x4578_6966, segment.integer(2) == 0 {
                if exifBlocks.isEmpty { orientation = Self.orientation(segment) }
                exifBlocks.append(start)
            }
        }
        return nil
    }

    private init?(png data: ImageHeaderBytes) {
        kind = .png
        var bytes = data
        guard bytes.integer(4) == 13, bytes.integer(4) == 0x4948_4452, let width = bytes.integer(4), let height = bytes.integer(4),
              bytes.skip(1), let color = bytes.integer(1), bytes.skip(7) else { return nil }
        (self.width, self.height) = (width, height)
        hasAlpha = color >= 4
        while let length = bytes.integer(4), let type = bytes.integer(4) {
            if type == 0x4944_4154 { return }
            guard let chunk = bytes.slice(length), bytes.skip(4) else { return nil }
            if type == 0x7452_4e53 { hasAlpha = true }
            if type == 0x6943_4350, length > 4096 { profileBlocks.append(chunk.position) }
            if type == 0x6558_4966 {
                if exifBlocks.isEmpty { orientation = Self.orientation(chunk) }
                exifBlocks.append(chunk.position)
            }
        }
        return nil
    }

    private init?(gif data: ImageHeaderBytes) {
        (kind, hasAlpha, isAnimated) = (.gif, true, true)
        var bytes = data
        guard bytes.skip(6), let width = bytes.integer(2, isLittleEndian: true), let height = bytes.integer(2, isLittleEndian: true) else { return nil }
        (self.width, self.height) = (width, height)
    }

    private init?(webP data: ImageHeaderBytes) {
        kind = .webP
        var bytes = data
        guard bytes.skip(12), let type = bytes.integer(4), let length = bytes.integer(4, isLittleEndian: true) else { return nil }
        switch type {
        case 0x5650_3858:
            guard var fields = bytes.slice(length), let flags = fields.integer(1), fields.skip(3), let width = fields.integer(3, isLittleEndian: true), let height = fields.integer(3, isLittleEndian: true) else { return nil }
            _ = bytes.skip(length & 1)
            (self.width, self.height, hasAlpha, isAnimated) = (width + 1, height + 1, flags & 0x10 != 0, flags & 0x02 != 0)
            while let type = bytes.integer(4), let length = bytes.integer(4, isLittleEndian: true) {
                guard let chunk = bytes.slice(length) else { return nil }
                if type == 0x414e_4d46 {
                    isAnimated = true
                    var frame = chunk
                    guard frameDurations.count < ImageDecodeLimits.maximumFrames else { return nil }
                    if frame.skip(12), let milliseconds = frame.integer(3, isLittleEndian: true) { frameDurations.append(Double(milliseconds) / 1000) }
                    largestFrameBytes = max(largestFrameBytes, length)
                }
                if type == 0x5650_3820 { guard let size = Self.frameSize(chunk), size == (self.width, self.height) else { return nil } }
                if type == 0x5650_384c { guard let header = Self.losslessHeader(chunk), (header.width, header.height) == (self.width, self.height) else { return nil } }
                if type == 0x4558_4946, length > 0 { exifBlocks.append(chunk.position) }
                _ = bytes.skip(length & 1)
            }
        case 0x5650_384c:
            guard let header = Self.losslessHeader(bytes) else { return nil }
            (width, height, hasAlpha) = header
        case 0x5650_3820:
            guard let size = Self.frameSize(bytes) else { return nil }
            (width, height) = size
        default:
            return nil
        }
    }

    private static func frameSize(_ data: ImageHeaderBytes) -> (Int, Int)? {
        var bytes = data
        guard bytes.skip(3), bytes.integer(3) == 0x9d012a, let width = bytes.integer(2, isLittleEndian: true), let height = bytes.integer(2, isLittleEndian: true) else { return nil }
        return (width & 0x3fff, height & 0x3fff)
    }

    private static func losslessHeader(_ data: ImageHeaderBytes) -> (width: Int, height: Int, hasAlpha: Bool)? {
        var bytes = data
        guard bytes.integer(1) == 0x2f, let fields = bytes.integer(4, isLittleEndian: true) else { return nil }
        return (fields & 0x3fff + 1, fields >> 14 & 0x3fff + 1, fields >> 28 & 1 != 0)
    }

    private static func orientation(_ data: ImageHeaderBytes) -> Int {
        var bytes = data
        guard let order = bytes.integer(2), order == 0x4949 || order == 0x4d4d else { return 1 }
        let isLittleEndian = order == 0x4949
        guard bytes.integer(2, isLittleEndian: isLittleEndian) == 42, let offset = bytes.integer(4, isLittleEndian: isLittleEndian), offset >= 8, bytes.skip(offset - 8),
              let count = bytes.integer(2, isLittleEndian: isLittleEndian) else { return 1 }
        for _ in 0 ..< count {
            guard let tag = bytes.integer(2, isLittleEndian: isLittleEndian), let type = bytes.integer(2, isLittleEndian: isLittleEndian), let count = bytes.integer(4, isLittleEndian: isLittleEndian),
                  let value = bytes.integer(2, isLittleEndian: isLittleEndian), bytes.skip(2) else { return 1 }
            if tag == 0x0112 { return type == 3 && count == 1 && (1 ... 8).contains(value) ? value : 1 }
        }
        return 1
    }
}
