import Foundation
import ImageDecodeTIFF
import ImageDecodeValidation
import TelegramRust

public struct HEIFTile {
    public let isAV1: Bool
    public let width: Int
    public let height: Int
    public let configuration: [UInt8]
    public let data: [UInt8]

    public static func aligned(_ side: Int) -> Int { (side + 63) / 64 * 64 }
    public static func largestCoded(_ side: Int) -> Int { aligned(max(side, 160)) }
}

public struct HEIFPlanes {
    let width: Int
    let height: Int
    let chromaWidth: Int
    let chromaHeight: Int
    let luma: [UInt8]
    let blue: [UInt8]
    let red: [UInt8]
    let matrix: Int
    let isFullRange: Bool

    public init?(width: Int, height: Int, chromaWidth: Int, chromaHeight: Int, luma: [UInt8], blue: [UInt8], red: [UInt8], matrix: Int, isFullRange: Bool) {
        guard ImageDecodeLimits.validSource(width: width, height: height), luma.count == width * height, blue.count == red.count else { return nil }
        if !blue.isEmpty {
            guard chromaWidth == width || chromaWidth == (width + 1) / 2, chromaHeight == height || chromaHeight == (height + 1) / 2,
                  blue.count == chromaWidth * chromaHeight else { return nil }
        }
        (self.width, self.height, self.chromaWidth, self.chromaHeight) = (width, height, chromaWidth, chromaHeight)
        (self.luma, self.blue, self.red, self.matrix, self.isFullRange) = (luma, blue, red, matrix, isFullRange)
    }
}

public enum HEIFColorSpace: Equatable {
    case sRGB
    case displayP3
    case profile(Data)
}

private struct HEIFStrip {
    let layer: HEIFPicture.Layer
    private(set) var tiles: [UInt8] = []
    private var band = -1

    init(_ layer: HEIFPicture.Layer) { self.layer = layer }

    mutating func load(_ line: Int, _ bytes: [UInt8], isCancelled: () -> Bool, decode: (HEIFTile) -> HEIFPlanes?) -> Bool {
        let next = line / layer.cell.height
        if next == band { return true }
        tiles.removeAll(keepingCapacity: true)
        tiles.reserveCapacity(layer.columns * (48 + layer.cell.width * layer.cell.height * 3 / 2))
        for column in 0 ..< layer.columns {
            if isCancelled() { return false }
            let coded = layer.pictures[next * layer.columns + column]
            var data: [UInt8] = []
            for extent in coded.data { data += bytes[extent] }
            guard let planes = decode(HEIFTile(isAV1: layer.codec == .av1, width: layer.cell.width, height: layer.cell.height, configuration: Array(bytes[coded.configuration]), data: data)) else { return false }
            let isGray = planes.blue.isEmpty
            tiles.append(numbers: [planes.width, planes.height, isGray ? 0 : planes.chromaWidth, isGray ? 0 : planes.chromaHeight, planes.matrix, planes.isFullRange ? 1 : 0])
            tiles += planes.luma
            tiles += planes.blue
            tiles += planes.red
        }
        band = next
        return true
    }
}

extension [UInt8] {
    fileprivate mutating func append(numbers: [Int]) {
        for number in numbers { append(littleEndian: Int64(number)) }
    }
}

extension HEIFPicture: RowPicture {
    public func premultipliedBGRA(width targetWidth: Int, height targetHeight: Int, isTurned: Bool, isCancelled: () -> Bool, decode: (HEIFTile) -> HEIFPlanes?) -> [UInt8]? {
        var setup: [UInt8] = []
        setup.append(numbers: [origin.x, origin.y, width, height] + numbers(colour) + [alpha == nil ? 0 : 1] + (alpha.map(numbers) ?? [0, 0, 0, 0, 0]))
        setup.append(numbers: [orientation, targetWidth, targetHeight, isTurned ? 1 : 0])
        switch colorSpace {
        case .sRGB: setup.append(numbers: [0])
        case .displayP3: setup.append(numbers: [1])
        case let .profile(data):
            setup.append(numbers: [2])
            setup += data
        }
        guard let session = telegram_images_heif_canvas_open(0, setup, setup.count).object else { return nil }
        defer { _ = loom_bridge_free(session) }
        var picture = HEIFStrip(colour), mask = alpha.map(HEIFStrip.init)
        var line = origin.y
        while line < origin.y + height {
            guard !isCancelled(), picture.load(line, bytes, isCancelled: isCancelled, decode: decode),
                  mask?.load(line, bytes, isCancelled: isCancelled, decode: decode) ?? true else { return nil }
            let tiles = mask.map { picture.tiles + $0.tiles } ?? picture.tiles
            guard telegram_images_heif_canvas_draw(session, tiles, tiles.count).bytes != nil else { return nil }
            line = [colour, alpha ?? colour].map { (line / $0.cell.height + 1) * $0.cell.height }.min() ?? line
        }
        return telegram_images_heif_canvas_pixels(session, [], 0).bytes
    }

    private func numbers(_ layer: Layer) -> [Int] {
        [layer.cell.width, layer.cell.height, layer.columns, layer.matrix, layer.range]
    }
}
