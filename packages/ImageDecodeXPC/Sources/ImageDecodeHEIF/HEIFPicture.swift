import Foundation
import ImageDecodeValidation
import TelegramRust

struct HEIFColor {
    var primaries: Int?
    var matrix: Int?
    var isFullRange: Bool?
    var profile: Range<Int>?
}

public struct HEIFPicture {
    enum Codec {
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
        let rows: Int
        let cell: (width: Int, height: Int)
        let size: (width: Int, height: Int)
        let pictures: [Coded]
        let color: HEIFColor
    }

    struct Area: Equatable {
        var x, y, width, height: Int
    }

    public let type: String
    public let width: Int
    public let height: Int
    public let orientation: Int
    public var hasAlpha: Bool { alpha != nil }
    let colour: Layer
    let alpha: Layer?
    let area: Area
    let bytes: [UInt8]

    public static func hasHeader(_ data: Data) -> Bool {
        let head = Array(data.prefix(12))
        var none: [UInt8] = []
        return telegram_images_heif_has_header(0, head, head.count, &none, 0) == TELEGRAM_RUST_DONE
    }

    public init?(_ bytes: [UInt8]) {
        guard let raw = telegram_images_heif_parse(0, bytes, bytes.count).bytes else { return nil }
        var offset = 0
        func u64() -> UInt64? {
            guard offset + 8 <= raw.count else { return nil }
            var value: UInt64 = 0
            for index in 0 ..< 8 { value |= UInt64(raw[offset + index]) << (index * 8) }
            offset += 8
            return value
        }
        func i64() -> Int? { u64().map { Int(Int64(bitPattern: $0)) } }
        func range() -> Range<Int>? {
            guard let lower = u64().map(Int.init), let upper = u64().map(Int.init), lower >= 0, lower <= upper, upper <= bytes.count else { return nil }
            return lower ..< upper
        }
        func layer() -> Layer? {
            guard let codecCode = u64(), let columns = u64().map(Int.init), let rows = u64().map(Int.init),
                  let cellWidth = u64().map(Int.init), let cellHeight = u64().map(Int.init),
                  let sizeWidth = u64().map(Int.init), let sizeHeight = u64().map(Int.init),
                  let colorFlags = u64(), let rawPrimaries = u64().map(Int.init), let rawMatrix = u64().map(Int.init),
                  let profileStart = u64().map(Int.init), let profileEnd = u64().map(Int.init),
                  let pictureCount = u64().map(Int.init), pictureCount >= 0 else { return nil }
            let codec: Codec
            switch codecCode {
            case 0: codec = .hevc
            case 1: codec = .av1
            default: return nil
            }
            var profile: Range<Int>?
            if colorFlags & (1 << 4) != 0 {
                guard profileStart >= 0, profileStart <= profileEnd, profileEnd <= bytes.count else { return nil }
                profile = profileStart ..< profileEnd
            }
            let color = HEIFColor(
                primaries: colorFlags & 1 != 0 ? rawPrimaries : nil,
                matrix: colorFlags & (1 << 1) != 0 ? rawMatrix : nil,
                isFullRange: colorFlags & (1 << 2) != 0 ? colorFlags & (1 << 3) != 0 : nil,
                profile: profile
            )
            var pictures: [Coded] = []
            pictures.reserveCapacity(pictureCount)
            for _ in 0 ..< pictureCount {
                guard let configuration = range(), let extentCount = u64().map(Int.init), extentCount >= 0 else { return nil }
                var extents: [Range<Int>] = []
                extents.reserveCapacity(extentCount)
                for _ in 0 ..< extentCount {
                    guard let extent = range() else { return nil }
                    extents.append(extent)
                }
                pictures.append(Coded(configuration: configuration, data: extents))
            }
            return Layer(codec: codec, columns: columns, rows: rows, cell: (cellWidth, cellHeight), size: (sizeWidth, sizeHeight), pictures: pictures, color: color)
        }
        guard let kindCode = u64(), let width = i64(), let height = i64(), let orientation = u64().map(Int.init),
              let areaX = i64(), let areaY = i64(), let areaWidth = i64(), let areaHeight = i64(),
              let hasAlphaFlag = u64() else { return nil }
        switch kindCode {
        case 0: type = "public.heic"
        case 1: type = "public.avif"
        case 2: type = "public.heif"
        default: return nil
        }
        guard let colour = layer() else { return nil }
        let alpha: Layer?
        if hasAlphaFlag != 0 {
            guard let parsed = layer() else { return nil }
            alpha = parsed
        } else {
            alpha = nil
        }
        guard offset == raw.count else { return nil }
        (self.width, self.height, self.orientation) = (width, height, orientation)
        (self.colour, self.alpha, self.area, self.bytes) = (colour, alpha, Area(x: areaX, y: areaY, width: areaWidth, height: areaHeight), bytes)
    }
}
