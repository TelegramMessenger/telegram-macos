import Foundation
import TelegramRust

public struct HEIFPicture {
    enum Codec: UInt8 {
        case hevc
        case av1
    }

    struct Coded {
        let configuration: Range<Int>
        let data: [Range<Int>]
    }

    struct Layer {
        let codec: Codec
        let columns: Int
        let cell: (width: Int, height: Int)
        let pictures: [Coded]
        let matrix: Int
        let range: Int
    }

    public let type: String
    public let width: Int
    public let height: Int
    public let orientation: Int
    public let bufferBytes: Int
    public var hasAlpha: Bool { alpha != nil }
    let colour: Layer
    let alpha: Layer?
    let origin: (x: Int, y: Int)
    let bytes: [UInt8]
    private let space: UInt8
    private let profile: Range<Int>?

    public var colorSpace: HEIFColorSpace {
        if let profile { return .profile(Data(bytes[profile])) }
        return space == 1 ? .displayP3 : .sRGB
    }

    public init?(_ bytes: [UInt8]) {
        guard let raw = telegram_images_heif_parse(0, bytes, bytes.count).bytes else { return nil }
        var reader = TelegramRustReader(raw)
        func range() -> Range<Int>? {
            guard let lower = reader.u64(), let upper = reader.u64(), lower <= upper, upper <= bytes.count else { return nil }
            return Int(lower) ..< Int(upper)
        }
        func layer() -> Layer? {
            guard let codec = reader.u8().flatMap(Codec.init(rawValue:)),
                  let columns = reader.count(), let width = reader.count(), let height = reader.count(),
                  let count = reader.items(of: 20), let matrix = reader.word(Int64.self), let rangeFlag = reader.u8() else { return nil }
            var pictures: [Coded] = []
            pictures.reserveCapacity(count)
            for _ in 0 ..< count {
                guard let configuration = range(), let extentCount = reader.items(of: 16) else { return nil }
                var extents: [Range<Int>] = []
                extents.reserveCapacity(extentCount)
                for _ in 0 ..< extentCount {
                    guard let extent = range() else { return nil }
                    extents.append(extent)
                }
                pictures.append(Coded(configuration: configuration, data: extents))
            }
            return Layer(codec: codec, columns: columns, cell: (width, height), pictures: pictures, matrix: Int(matrix), range: Int(rangeFlag))
        }
        guard let type = reader.string(), let width = reader.word(Int.self), let height = reader.word(Int.self),
              let orientation = reader.word(Int.self), let x = reader.word(Int.self), let y = reader.word(Int.self),
              let bufferBytes = reader.u64().flatMap(Int.init(exactly:)), let space = reader.u8(), space <= 2 else { return nil }
        self.space = space
        if space == 2 {
            guard let profile = range() else { return nil }
            self.profile = profile
        } else {
            profile = nil
        }
        guard let hasAlpha = reader.u8(), let colour = layer() else { return nil }
        if hasAlpha != 0 {
            guard let mask = layer() else { return nil }
            alpha = mask
        } else {
            alpha = nil
        }
        guard reader.offset == raw.count else { return nil }
        self.type = type
        self.width = width
        self.height = height
        self.orientation = orientation
        self.origin = (x, y)
        self.bufferBytes = bufferBytes
        self.colour = colour
        self.bytes = bytes
    }
}
