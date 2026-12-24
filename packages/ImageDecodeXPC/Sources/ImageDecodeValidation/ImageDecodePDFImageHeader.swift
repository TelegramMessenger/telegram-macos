import Foundation

public struct ImageDecodePDFImageHeader: Equatable {
    private enum BoxType {
        static let header = 0x6a70_3268
        static let imageHeader = 0x6968_6472
        static let codestream = 0x6a70_3263
    }

    public let width: Int
    public let height: Int
    public let bitsPerComponent: Int

    public init?(_ data: Data) {
        let bytes = ImageHeaderBytes(data)
        guard let header = Self.jpeg(bytes) ?? Self.codestream(bytes) ?? Self.container(bytes) else { return nil }
        self = header
    }

    private init?(width: Int, height: Int, bitsPerComponent: Int) {
        guard (1 ... 65536).contains(width), (1 ... 65536).contains(height), (1 ... 32).contains(bitsPerComponent) else { return nil }
        self.width = width
        self.height = height
        self.bitsPerComponent = bitsPerComponent
    }

    private static func jpeg(_ data: ImageHeaderBytes) -> Self? {
        var bytes = data, frame: Self?
        guard bytes.integer(2) == 0xffd8 else { return nil }
        while let marker = bytes.jpegMarker() {
            switch marker {
            case 0x01, 0xd0 ... 0xd7:
                continue
            case 0xc0 ... 0xc3, 0xc9 ... 0xcb:
                guard frame == nil, let length = bytes.integer(2), let depth = bytes.integer(1), let height = bytes.integer(2),
                      let width = bytes.integer(2), let components = bytes.integer(1), components > 0,
                      length == 8 + components * 3, bytes.skip(components * 3),
                      let header = Self(width: width, height: height, bitsPerComponent: depth) else { return nil }
                frame = header
            case 0xc4, 0xcc, 0xdb ... 0xdd, 0xe0 ... 0xef, 0xfe:
                guard let length = bytes.integer(2), bytes.skip(max(0, length - 2)) else { return nil }
            case 0xda:
                return frame
            default:
                return nil
            }
        }
        return nil
    }

    private static func container(_ data: ImageHeaderBytes) -> Self? {
        var boxes = data, declared: Self?
        guard boxes.integer(4) == 12, boxes.integer(4) == 0x6a50_2020, boxes.integer(4) == 0x0d0a_870a else { return nil }
        while let box = boxes.jpeg2000Box() {
            switch box.type {
            case BoxType.header:
                guard declared == nil, let header = imageHeader(box.content) else { return nil }
                declared = header
            case BoxType.codestream:
                guard let declared = declared, let decoded = codestream(box.content) else { return nil }
                return Self(width: max(declared.width, decoded.width), height: max(declared.height, decoded.height),
                            bitsPerComponent: max(declared.bitsPerComponent, decoded.bitsPerComponent))
            default:
                continue
            }
        }
        return nil
    }

    private static func imageHeader(_ data: ImageHeaderBytes) -> Self? {
        var boxes = data
        guard let box = boxes.jpeg2000Box(), box.type == BoxType.imageHeader else { return nil }
        var bytes = box.content
        guard let height = bytes.integer(4), let width = bytes.integer(4), bytes.skip(2), let depth = bytes.integer(1) else { return nil }
        return Self(width: width, height: height, bitsPerComponent: depth == 255 ? 1 : (depth & 127) + 1)
    }

    private static func codestream(_ data: ImageHeaderBytes) -> Self? {
        var bytes = data, depth = 0
        guard bytes.integer(4) == 0xff4f_ff51, let length = bytes.integer(2), bytes.skip(2),
              let right = bytes.integer(4), let bottom = bytes.integer(4), let left = bytes.integer(4), let top = bytes.integer(4),
              bytes.skip(16), let components = bytes.integer(2), length == 38 + components * 3 else { return nil }
        for _ in 0 ..< components {
            guard let precision = bytes.integer(1), bytes.skip(2) else { return nil }
            depth = max(depth, (precision & 127) + 1)
        }
        return Self(width: right - left, height: bottom - top, bitsPerComponent: depth)
    }
}

struct ImageHeaderBytes {
    private let data: Data
    private var index: Int
    private let end: Int

    var position: Int { index - data.startIndex }

    init(_ data: Data) {
        self.init(data, data.startIndex ..< data.endIndex)
    }

    private init(_ data: Data, _ range: Range<Int>) {
        self.data = data
        index = range.lowerBound
        end = range.upperBound
    }

    mutating func integer(_ count: Int, isLittleEndian: Bool = false) -> Int? {
        guard count <= end - index else { return nil }
        var value = 0
        for place in 0 ..< count {
            value = isLittleEndian ? value | Int(data[index]) << (8 * place) : value << 8 | Int(data[index])
            index += 1
        }
        return value
    }

    mutating func slice(_ count: Int) -> ImageHeaderBytes? {
        guard count >= 0, count <= end - index else { return nil }
        index += count
        return ImageHeaderBytes(data, index - count ..< index)
    }

    mutating func skip(_ count: Int) -> Bool {
        guard count <= end - index else { return false }
        index += count
        return true
    }

    mutating func jpegMarker() -> UInt8? {
        while index < end {
            while index < end, data[index] != 0xff { index += 1 }
            while index < end, data[index] == 0xff { index += 1 }
            guard index < end else { return nil }
            index += 1
            if data[index - 1] != 0 { return data[index - 1] }
        }
        return nil
    }

    mutating func jpeg2000Box() -> (type: Int, content: ImageHeaderBytes)? {
        let start = index
        guard let short = integer(4), let type = integer(4),
              let length = short == 1 ? integer(8) : short == 0 ? end - start : short, length >= index - start else { return nil }
        let content = index ..< start + min(length, end - start)
        index = content.upperBound
        return (type, ImageHeaderBytes(data, content))
    }
}
