import BoundedInflate
import Foundation
import ImageDecodeValidation

public struct PhotoshopPicture: RowPicture {
    private enum Packing: Int {
        case raw = 0, packBits, zip, zipPrediction
    }

    private enum Mode: Int {
        case bitmap = 0
        case gray = 1
        case indexed = 2
        case rgb = 3
        case cmyk = 4
        case duotone = 8
        case lab = 9

        var channels: Int { self == .cmyk ? 4 : self == .rgb || self == .lab ? 3 : 1 }
        var depths: [Int] { self == .bitmap ? [1] : self == .indexed || self == .duotone ? [8] : self == .cmyk || self == .lab ? [8, 16] : [8, 16, 32] }
    }

    public static let type = "com.adobe.photoshop-image"
    private static let signature: [UInt8] = [0x38, 0x42, 0x50, 0x53, 0, 1]
    private static let profileBytes = 8 * 1024 * 1024
    private static let mostRowPixels = 64

    public let width: Int
    public let height: Int
    public private(set) var orientation = 1
    public var hasAlpha: Bool { hasAlphaPlane || transparentIndex != nil }
    private var hasAlphaPlane = false
    private var transparentIndex: UInt16?
    private let bytes: [UInt8]
    private let mode: Mode
    private let depth: Int
    private let palette: Range<Int>
    private let channels: Int
    private let packing: Packing
    private let start: Int
    private var profile: Range<Int>?

    public static func matches(_ data: Data) -> Bool { data.starts(with: signature) }

    public init?(_ bytes: [UInt8]) {
        let file = Reader(bytes: bytes)
        guard bytes.starts(with: Self.signature), let channels = file.integer(12, 2), (1 ... 56).contains(channels),
              let height = file.integer(14, 4), let width = file.integer(18, 4), ImageDecodeLimits.validSource(width: width, height: height),
              let depth = file.integer(22, 2), let mode = file.integer(24, 2).flatMap(Mode.init), channels >= mode.channels, mode.depths.contains(depth),
              let palette = file.section(26), mode != .indexed || palette.count == 768,
              let resources = file.section(palette.upperBound), let layers = file.section(resources.upperBound),
              let packing = file.integer(layers.upperBound, 2).flatMap(Packing.init) else { return nil }
        (self.bytes, self.width, self.height, self.mode, self.depth, self.palette) = (bytes, width, height, mode, depth, palette)
        (self.channels, self.packing, start) = (channels, packing, layers.upperBound + 2)
        switch packing {
        case .raw: guard bytes.count - start >= compositeBytes else { return nil }
        case .packBits: guard bytes.count - start >= channels * height * 2 else { return nil }
        case .zip, .zipPrediction:
            guard packing != .zipPrediction || depth != 1, file.hasZlibHeader(at: start),
                  inflateBytes <= TIFFPicture.maximumRawBytes else { return nil }
        }
        var isTransparent = layers.count > 5 && bytes[layers.lowerBound + 4] >= 0x80
        var place = resources.lowerBound
        while let resource = file.resource(at: place, before: resources.upperBound) {
            switch resource.number {
            case 1039: profile = resource.content
            case 1047 where mode == .indexed && resource.content.count == 2:
                if let index = file.integer(resource.content.lowerBound, 2), index < 256 { transparentIndex = UInt16(index) }
            case 1053: isTransparent = file.integer(resource.content.lowerBound, 4) == 0
            case 1057: guard resource.content.count < 5 || bytes[resource.content.lowerBound + 4] != 0 else { return nil }
            case 1058: orientation = TIFFBytes(Array(bytes[resource.content])).flatMap { exif in exif.integer(at: 4, size: 4).flatMap { TIFFDirectory(exif, at: $0) }?.value(.orientation, in: exif) }.flatMap { (1 ... 8).contains($0) ? $0 : nil } ?? 1
            default: break
            }
            place = resource.next
        }
        hasAlphaPlane = isTransparent && channels > mode.channels
    }

    private var rowBytes: Int { (width * depth + 7) / 8 }
    private var compositeBytes: Int { channels * height * rowBytes }
    private var inflateBytes: Int { 3 * compositeBytes + 2 * TIFFCompression.spareBytes }
    private var samples: Int { mode.channels + (hasAlphaPlane ? 1 : 0) }

    public var bufferBytes: Int {
        let base = width * Self.mostRowPixels + (profile.map { $0.count + Self.profileBytes } ?? 0)
        switch packing {
        case .raw: return base
        case .packBits: return base + samples * height * 8
        case .zip, .zipPrediction: return base + inflateBytes
        }
    }

    public func premultipliedBGRA(width targetWidth: Int, height targetHeight: Int, isTurned: Bool, isCancelled: () -> Bool) -> [UInt8]? {
        guard (1 ... width).contains(targetWidth), (1 ... height).contains(targetHeight), !isCancelled() else { return nil }
        let source: [UInt8], offset: Int
        switch packing {
        case .raw, .packBits:
            source = bytes
            offset = start
        case .zip, .zipPrediction:
            guard let decoded = BoundedInflate.decompress(bytes, in: start ..< bytes.count, format: .zlib, maximumOutputSize: compositeBytes),
                  decoded.count == compositeBytes, !isCancelled() else { return nil }
            source = decoded
            offset = 0
        }
        let painter = painter(), places = packing == .packBits ? packedRows() : []
        var line = [UInt8](repeating: 0, count: packing == .zipPrediction ? rowBytes : 0)
        var scratch = [UInt8](repeating: 0, count: depth == 32 ? line.count : 0)
        var scaler = TIFFScaler(from: (width, height), to: (targetWidth, targetHeight))
        var values = [UInt16](repeating: 0, count: width * samples), row = [UInt8](repeating: 0, count: width * 4)
        for y in 0 ..< height {
            if y & 63 == 0, isCancelled() { return nil }
            for channel in 0 ..< samples {
                let index = channel * height + y
                switch packing {
                case .packBits:
                    let line = TIFFCompression.packBits.expanded(bytes, in: places[index] ..< places[index + 1], size: rowBytes, isCancelled: { false })
                    unpack(line + [UInt8](repeating: 0, count: rowBytes - line.count), from: 0, channel: channel, into: &values)
                case .zipPrediction:
                    let from = index * rowBytes
                    line.replaceSubrange(0 ..< rowBytes, with: source[from ..< from + rowBytes])
                    TIFFPicture.undoPrediction(&line, scratch: &scratch, bits: depth, step: 1, floatingPoint: depth == 32, littleEndian: false)
                    unpack(line, from: 0, channel: channel, into: &values)
                case .raw, .zip:
                    unpack(source, from: offset + index * rowBytes, channel: channel, into: &values)
                }
            }
            painter.paint(values, count: width, into: &row, at: 0)
            if let transparentIndex {
                for x in 0 ..< width where values[x * samples] == transparentIndex {
                    let offset = x * 4
                    (row[offset], row[offset + 1], row[offset + 2], row[offset + 3]) = (0, 0, 0, 0)
                }
            }
            scaler.append(row)
        }
        return isTurned ? TIFFScaler.turned(scaler.pixels, width: targetWidth, height: targetHeight, orientation: orientation) : scaler.pixels
    }

    private func packedRows() -> [Int] {
        let counts = Reader(bytes: bytes)
        var place = start + channels * height * 2, places: [Int] = []
        places.reserveCapacity(samples * height + 1)
        for index in 0 ... samples * height {
            places.append(min(place, bytes.count))
            if index < samples * height { place += counts.integer(start + index * 2, 2) ?? 0 }
        }
        return places
    }

    private func unpack(_ line: [UInt8], from place: Int, channel: Int, into values: inout [UInt16]) {
        let inverted: UInt16 = mode == .cmyk && channel < 4 ? .max : 0, step = samples
        var output = channel
        for column in 0 ..< width {
            switch depth {
            case 1: values[output] = UInt16(line[place + column / 8] >> UInt8(7 - column % 8) & 1)
            case 8: values[output] = (UInt16(line[place + column]) ^ inverted) & 0xff
            case 16: values[output] = (UInt16(line[place + column * 2]) << 8 | UInt16(line[place + column * 2 + 1])) ^ inverted
            default:
                let level = Float(bitPattern: (0 ..< 4).reduce(UInt32(0)) { $0 << 8 | UInt32(line[place + column * 4 + $1]) })
                values[output] = level > 0 ? UInt16(min(level, 1) * 65535 + 0.5) : 0
            }
            output += step
        }
    }

    private func painter() -> TIFFPainter {
        let levels = depth == 1 ? 2 : depth == 8 ? 256 : 65536, highest = levels - 1
        let scale = (0 ..< levels).map { UInt8(($0 * 510 + highest) / (2 * highest)) }
        let profile = mode == .cmyk ? nil : profile.flatMap { TIFFProfile(bytes[$0], levels: levels) }.flatMap { $0.channels == mode.channels ? $0 : nil }
        let colors: TIFFPainter.Colors
        switch mode {
        case .bitmap: colors = .table([SIMD3(repeating: 255), .zero])
        case .gray, .duotone: colors = .table((0 ..< levels).map { profile?.grayColor($0) ?? SIMD3(repeating: scale[$0]) })
        case .indexed: colors = .table((palette.lowerBound ..< palette.lowerBound + 256).map { SIMD3(bytes[$0], bytes[$0 + 256], bytes[$0 + 512]) })
        case .rgb: colors = profile.map { .profile($0) } ?? .rgb
        case .cmyk: colors = .cmyk(self.profile.flatMap { TIFFCMYK(bytes[$0], levels: levels) })
        case .lab: colors = .lab(TIFFLab(levels: levels))
        }
        var blend: TIFFPainter.Blend = hasAlphaPlane ? .overWhite : .opaque
        if hasAlphaPlane, case .cmyk(.some) = colors { blend = .associated }
        return TIFFPainter(colors: colors, blend: blend, samples: samples, channels: mode.channels, scale: scale)
    }

    private struct Reader {
        let bytes: [UInt8]

        func integer(_ offset: Int, _ size: Int) -> Int? {
            guard offset <= bytes.count - size else { return nil }
            return (0 ..< size).reduce(0) { $0 << 8 | Int(bytes[offset + $1]) }
        }

        func hasZlibHeader(at offset: Int) -> Bool {
            guard bytes.count - offset >= 8, let header = integer(offset, 2) else { return false }
            return header >> 12 <= 7 && (header >> 8) & 15 == 8 && header & 32 == 0 && header % 31 == 0
        }

        func section(_ offset: Int) -> Range<Int>? {
            guard let count = integer(offset, 4), count <= bytes.count - offset - 4 else { return nil }
            return offset + 4 ..< offset + 4 + count
        }

        func resource(at offset: Int, before end: Int) -> (number: Int, content: Range<Int>, next: Int)? {
            guard offset < end, integer(offset, 4) == 0x3842_494d, let number = integer(offset + 4, 2), let name = integer(offset + 6, 1),
                  let content = section(offset + 6 + (name + 2) & ~1), content.upperBound <= end else { return nil }
            return (number, content, content.upperBound + content.count & 1)
        }
    }
}
