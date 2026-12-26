import Foundation
import ImageDecodeTIFF
import ImageDecodeValidation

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

private struct HEIFConversion {
    private let lumaScale, black, redFromRed, greenFromBlue, greenFromRed, blueFromBlue: Int
    private let isIdentity: Bool

    init(matrix: Int, isFullRange: Bool) {
        let weights: (red: Double, blue: Double)
        switch matrix {
        case 1: weights = (0.2126, 0.0722)
        case 4: weights = (0.30, 0.11)
        case 7: weights = (0.212, 0.087)
        case 9, 10: weights = (0.2627, 0.0593)
        default: weights = (0.299, 0.114)
        }
        let green = 1 - weights.red - weights.blue, chroma = isFullRange ? 1 : 255.0 / 224
        func fixed(_ value: Double) -> Int { Int((value * 65536).rounded()) }
        isIdentity = matrix == 0
        lumaScale = fixed(isFullRange ? 1 : 255.0 / 219)
        black = isFullRange ? 0 : 16
        redFromRed = fixed(2 * (1 - weights.red) * chroma)
        greenFromBlue = fixed(2 * weights.blue * (1 - weights.blue) / green * chroma)
        greenFromRed = fixed(2 * weights.red * (1 - weights.red) / green * chroma)
        blueFromBlue = fixed(2 * (1 - weights.blue) * chroma)
    }

    static func byte(_ value: Int) -> UInt8 { UInt8(truncatingIfNeeded: min(255, max(0, value))) }

    func gray(_ luma: Int) -> UInt8 {
        Self.byte(((luma - black) * lumaScale + 32768) >> 16)
    }

    func color(_ luma: Int, _ blue: Int, _ red: Int) -> (red: UInt8, green: UInt8, blue: UInt8) {
        if isIdentity { return (Self.byte(red), Self.byte(luma), Self.byte(blue)) }
        let level = (luma - black) * lumaScale + 32768, u = blue - 128, v = red - 128
        return (Self.byte((level + redFromRed * v) >> 16), Self.byte((level - greenFromBlue * u - greenFromRed * v) >> 16), Self.byte((level + blueFromBlue * u) >> 16))
    }
}

private struct HEIFStrip {
    let layer: HEIFPicture.Layer
    private(set) var tiles: [HEIFPlanes] = []
    private(set) var conversions: [HEIFConversion] = []
    private var band = -1

    init(_ layer: HEIFPicture.Layer) { self.layer = layer }

    mutating func load(_ line: Int, _ bytes: [UInt8], isCancelled: () -> Bool, decode: (HEIFTile) -> HEIFPlanes?) -> Bool {
        let next = line / layer.cell.height
        if next == band { return true }
        tiles.removeAll(keepingCapacity: true)
        conversions.removeAll(keepingCapacity: true)
        for column in 0 ..< layer.columns {
            if isCancelled() { return false }
            let coded = layer.pictures[next * layer.columns + column]
            var data: [UInt8] = []
            for extent in coded.data { data += bytes[extent] }
            guard let planes = decode(HEIFTile(isAV1: layer.codec == .av1, width: layer.cell.width, height: layer.cell.height, configuration: Array(bytes[coded.configuration]), data: data)),
                  planes.width == layer.cell.width, planes.height == layer.cell.height else { return false }
            tiles.append(planes)
            conversions.append(HEIFConversion(matrix: layer.color.matrix.flatMap { $0 == 2 ? nil : $0 } ?? planes.matrix, isFullRange: layer.color.isFullRange ?? planes.isFullRange))
        }
        band = next
        return true
    }
}

extension HEIFPlanes {
    fileprivate func chroma(_ plane: [UInt8], _ x: Int, _ y: Int) -> Int {
        var left = x, right = x, top = y, bottom = y
        if chromaWidth < width {
            left = x / 2
            right = min(chromaWidth - 1, left + (x & 1))
        }
        if chromaHeight < height {
            top = y / 2
            bottom = min(chromaHeight - 1, top + (y & 1))
        }
        let upper = Int(plane[top * chromaWidth + left]) + Int(plane[top * chromaWidth + right])
        let lower = Int(plane[bottom * chromaWidth + left]) + Int(plane[bottom * chromaWidth + right])
        return (upper + lower + 2) >> 2
    }
}

extension HEIFPicture: RowPicture {
    public var bufferBytes: Int { decodingBytes }
}

extension HEIFPicture {
    static let decoderBytesPerPixel = 12
    static let decoderBytes = 8 * 1024 * 1024

    public var colorSpace: HEIFColorSpace {
        if let profile = colour.color.profile { return .profile(Data(bytes[profile])) }
        return colour.color.primaries == 12 ? .displayP3 : .sRGB
    }

    private var profile: TIFFProfile? {
        switch colorSpace {
        case .sRGB: return nil
        case .displayP3: return TIFFProfile.displayP3
        case let .profile(data): return TIFFProfile(ArraySlice(data), levels: 256).flatMap { $0.channels == 3 ? $0 : nil }
        }
    }

    public var decodingBytes: Int {
        let layers = [colour] + (alpha.map { [$0] } ?? [])
        let kept = layers.reduce(0) { $0 + $1.columns * $1.cell.width * $1.cell.height * 3 }
        let frame = layers.map { HEIFTile.largestCoded($0.cell.width) * HEIFTile.largestCoded($0.cell.height) }.max() ?? 0
        let coded = layers.flatMap(\.pictures).map { $0.data.reduce(0) { $0 + $1.count } }.max() ?? 0
        return area.width * 4 + kept + frame * Self.decoderBytesPerPixel + coded * 2 + Self.decoderBytes
    }

    public func premultipliedBGRA(width targetWidth: Int, height targetHeight: Int, isTurned: Bool, isCancelled: () -> Bool, decode: (HEIFTile) -> HEIFPlanes?) -> [UInt8]? {
        guard (1 ... area.width).contains(targetWidth), (1 ... area.height).contains(targetHeight) else { return nil }
        var scaler = TIFFScaler(from: (area.width, area.height), to: (targetWidth, targetHeight))
        var picture = HEIFStrip(colour), mask = alpha.map(HEIFStrip.init)
        var row = [UInt8](repeating: 0, count: area.width * 4)
        let managed = profile
        for line in area.y ..< area.y + area.height {
            if line & 63 == 0, isCancelled() { return nil }
            guard picture.load(line, bytes, isCancelled: isCancelled, decode: decode),
                  mask?.load(line, bytes, isCancelled: isCancelled, decode: decode) ?? true else { return nil }
            for index in 0 ..< area.width {
                let x = area.x + index, column = x / colour.cell.width, localX = x % colour.cell.width, localY = line % colour.cell.height
                let planes = picture.tiles[column], conversion = picture.conversions[column], luma = Int(planes.luma[localY * planes.width + localX])
                var color: (red: UInt8, green: UInt8, blue: UInt8)
                if planes.blue.isEmpty {
                    let gray = conversion.gray(luma)
                    color = (gray, gray, gray)
                } else {
                    color = conversion.color(luma, planes.chroma(planes.blue, localX, localY), planes.chroma(planes.red, localX, localY))
                }
                if let managed = managed {
                    let matched = managed.color(Int(color.red), Int(color.green), Int(color.blue))
                    color = (matched.x, matched.y, matched.z)
                }
                var opacity = 255
                if let mask = mask {
                    let cell = mask.layer.cell, column = x / cell.width, planes = mask.tiles[column]
                    opacity = Int(mask.conversions[column].gray(Int(planes.luma[line % cell.height * planes.width + x % cell.width])))
                }
                row[index * 4] = UInt8(truncatingIfNeeded: (Int(color.blue) * opacity + 127) / 255)
                row[index * 4 + 1] = UInt8(truncatingIfNeeded: (Int(color.green) * opacity + 127) / 255)
                row[index * 4 + 2] = UInt8(truncatingIfNeeded: (Int(color.red) * opacity + 127) / 255)
                row[index * 4 + 3] = UInt8(truncatingIfNeeded: opacity)
            }
            scaler.append(row)
        }
        return isTurned ? TIFFScaler.turned(scaler.pixels, width: targetWidth, height: targetHeight, orientation: orientation) : scaler.pixels
    }
}
