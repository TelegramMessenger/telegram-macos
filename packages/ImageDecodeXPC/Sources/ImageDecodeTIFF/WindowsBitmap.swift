import Foundation
import ImageDecodeValidation

public struct WindowsBitmap {
    private enum AlphaMode {
        case none
        case explicit
        case auto
    }

    private struct Channel {
        let shift: Int
        let maximum: UInt64

        init?(_ mask: UInt32) {
            guard mask != 0 else { return nil }
            shift = mask.trailingZeroBitCount
            let scaled = mask >> shift
            guard scaled & (scaled &+ 1) == 0 else { return nil }
            maximum = UInt64(scaled)
        }

        func byte(_ pixel: UInt32) -> Int {
            let value = UInt64(pixel >> shift) & maximum
            return Int((value * 255 + maximum / 2) / maximum)
        }
    }

    public static let type = "com.microsoft.bmp"
    private static let signature: [UInt8] = [0x42, 0x4d]

    public let width: Int
    public let height: Int
    public let hasAlpha: Bool
    private let bytes: [UInt8]
    private let bits: Int
    private let offset: Int
    private let rowBytes: Int
    private let palette: Int
    private let paletteEntry: Int
    private let colors: Int
    private let topDown: Bool
    private let rgb565: Bool
    private let fields: (red: Channel, green: Channel, blue: Channel, alpha: Channel?)?
    private let alphaMode: AlphaMode
    private let compressed: Range<Int>?

    public static func matches(_ data: Data) -> Bool { data.starts(with: signature) }

    public init?(_ data: Data) { self.init([UInt8](data)) }

    public init?(_ bytes: [UInt8]) {
        func u16(_ i: Int) -> Int { Int(bytes[i]) | Int(bytes[i + 1]) << 8 }
        func u32(_ i: Int) -> UInt32 {
            UInt32(bytes[i]) | (UInt32(bytes[i + 1]) << 8) | (UInt32(bytes[i + 2]) << 16) | (UInt32(bytes[i + 3]) << 24)
        }
        guard bytes.count >= 26, bytes.starts(with: Self.signature) else { return nil }
        let fileSize = u32(2), rawOffset = u32(10), info = u32(14)
        guard [12, 16, 40, 64, 108, 124].contains(info) else { return nil }
        let headerEnd = 14 + Int(info)
        guard bytes.count >= headerEnd else { return nil }

        let rawWidth: Int, signedHeight: Int, planes: Int, parsedBits: Int
        let compression: UInt32, sizeImage: UInt32, rawColors: UInt32
        if info == 12 {
            rawWidth = u16(18)
            signedHeight = u16(20)
            planes = u16(22)
            parsedBits = u16(24)
            (compression, sizeImage, rawColors, paletteEntry) = (0, 0, 0, 3)
        } else if info == 16 {
            rawWidth = Int(Int32(bitPattern: u32(18)))
            signedHeight = Int(Int32(bitPattern: u32(22)))
            planes = u16(26)
            parsedBits = u16(28)
            (compression, sizeImage, rawColors, paletteEntry) = (0, 0, 0, 3)
        } else {
            rawWidth = Int(Int32(bitPattern: u32(18)))
            signedHeight = Int(Int32(bitPattern: u32(22)))
            planes = u16(26)
            parsedBits = u16(28)
            compression = u32(30)
            sizeImage = u32(34)
            rawColors = u32(46)
            paletteEntry = 4
        }
        guard planes == 1, rawWidth > 0, signedHeight != 0, signedHeight != Int(Int32.min) else { return nil }
        width = rawWidth
        height = abs(signedHeight)
        topDown = signedHeight < 0
        guard ImageDecodeLimits.validSource(width: width, height: height) else { return nil }
        guard [1, 2, 4, 8, 16, 24, 32].contains(parsedBits) else { return nil }
        bits = parsedBits

        if info >= 108 {
            guard [0, 0x7352_4742, 0x5769_6e20].contains(u32(70)) else { return nil }
        }

        let rle = (compression == 1 && bits == 8) || (compression == 2 && bits == 4)
        if compression == 3 {
            guard info >= 40, info != 64, bits == 16 || bits == 32, bytes.count >= 66 else { return nil }
            let r = u32(54), g = u32(58), b = u32(62)
            let alpha = info >= 108 ? u32(66) : 0
            let limit = UInt64(1) << bits
            guard UInt64(r | g | b | alpha) < limit, r & g == 0, (r | g) & b == 0, (r | g | b) & alpha == 0,
                  let red = Channel(r), let green = Channel(g), let blue = Channel(b) else { return nil }
            let opacity = Channel(alpha)
            guard alpha == 0 || opacity != nil else { return nil }
            rgb565 = bits == 16 && (r, g, b) == (0xf800, 0x07e0, 0x001f)
            let standard = bits == 32 && (r, g, b) == (0xff0000, 0xff00, 0xff) && (alpha == 0 || alpha == 0xff00_0000)
            fields = rgb565 || standard ? nil : (red, green, blue, opacity)
            palette = headerEnd + (info == 40 ? 12 : 0)
            alphaMode = alpha != 0 ? .explicit : .none
        } else {
            guard compression == 0 || rle else { return nil }
            rgb565 = false
            fields = nil
            palette = headerEnd
            alphaMode = compression == 0 && bits == 32 && (info == 12 || info == 16 || info >= 108) ? .auto : .none
        }
        hasAlpha = alphaMode != .none

        let parsedFileSize = Int(exactly: fileSize) ?? 0
        let effectiveEnd = (parsedFileSize == 0 || parsedFileSize > bytes.count) ? bytes.count : parsedFileSize
        guard let parsedOffset = Int(exactly: rawOffset), parsedOffset >= palette, parsedOffset <= effectiveEnd else { return nil }
        offset = parsedOffset

        let maximumColors = bits <= 8 ? 1 << bits : 0
        if bits <= 8 {
            if rawColors == 0 {
                let available = (parsedOffset - palette) / paletteEntry
                guard available >= 1 else { return nil }
                colors = min(maximumColors, available)
            } else {
                guard let count = Int(exactly: rawColors), count <= maximumColors else { return nil }
                let (palBytes, ov) = count.multipliedReportingOverflow(by: paletteEntry)
                guard !ov, palBytes <= parsedOffset - palette else { return nil }
                colors = count
            }
        } else {
            if rawColors > 0 {
                guard let count = Int(exactly: rawColors), count <= 65536 else { return nil }
                let (palBytes, ov) = count.multipliedReportingOverflow(by: paletteEntry)
                guard !ov, palBytes <= parsedOffset - palette else { return nil }
            }
            colors = 0
        }

        let (bitWidth, ov1) = width.multipliedReportingOverflow(by: bits)
        let (paddedBits, ov2) = bitWidth.addingReportingOverflow(31)
        guard !ov1, !ov2 else { return nil }
        rowBytes = (paddedBits / 32) * 4

        if rle {
            guard !topDown else { return nil }
            if sizeImage > 0 {
                guard let sz = Int(exactly: sizeImage), sz <= effectiveEnd - parsedOffset else { return nil }
                compressed = parsedOffset ..< parsedOffset + sz
            } else {
                guard parsedOffset < effectiveEnd else { return nil }
                compressed = parsedOffset ..< effectiveEnd
            }
        } else {
            let (needed, ov3) = rowBytes.multipliedReportingOverflow(by: height)
            guard !ov3, needed <= effectiveEnd - parsedOffset else { return nil }
            if sizeImage != 0 {
                guard let sz = Int(exactly: sizeImage), sz >= needed else { return nil }
            }
            compressed = nil
        }
        self.bytes = bytes
    }

    public var bufferBytes: Int {
        width * 8 + (compressed == nil ? 0 : width * height) + 256
    }

    public func premultipliedBGRA(width targetWidth: Int, height targetHeight: Int, isCancelled: () -> Bool) -> (pixels: [UInt8], opaque: Bool)? {
        guard (1 ... width).contains(targetWidth), (1 ... height).contains(targetHeight) else { return nil }
        var indices: [UInt8]?
        if let compressed {
            guard let unpacked = unpack(stream: compressed, isCancelled: isCancelled) else { return nil }
            indices = unpacked
        }
        let useAutoAlpha: Bool
        if alphaMode == .auto {
            var found = false
            outer: for y in 0 ..< height {
                if y & 63 == 0, isCancelled() { return nil }
                let rowStart = offset + y * rowBytes
                for x in 0 ..< width {
                    if bytes[rowStart + x * 4 + 3] != 0 {
                        found = true
                        break outer
                    }
                }
            }
            useAutoAlpha = found
        } else {
            useAutoAlpha = false
        }
        var scaler = TIFFScaler(from: (width, height), to: (targetWidth, targetHeight))
        var row = [UInt8](repeating: 0, count: width * 4)
        for y in 0 ..< height {
            if y & 63 == 0, isCancelled() { return nil }
            let rowStart = offset + (topDown ? y : height - 1 - y) * rowBytes
            for x in 0 ..< width {
                let r: Int, g: Int, b: Int, a: Int
                if bits <= 8 {
                    let index: Int
                    if let indices {
                        index = Int(indices[y * width + x])
                    } else {
                        let byteIndex = rowStart + x * bits / 8
                        index = (Int(bytes[byteIndex]) >> (8 - bits - x * bits % 8)) & ((1 << bits) - 1)
                    }
                    guard index < colors else { return nil }
                    let entry = palette + index * paletteEntry
                    b = Int(bytes[entry])
                    g = Int(bytes[entry + 1])
                    r = Int(bytes[entry + 2])
                    a = 255
                } else if let fields {
                    let i = rowStart + x * (bits / 8)
                    var word = UInt32(bytes[i]) | (UInt32(bytes[i + 1]) << 8)
                    if bits == 32 {
                        word |= (UInt32(bytes[i + 2]) << 16) | (UInt32(bytes[i + 3]) << 24)
                    }
                    r = fields.red.byte(word)
                    g = fields.green.byte(word)
                    b = fields.blue.byte(word)
                    a = fields.alpha?.byte(word) ?? 255
                } else if bits == 16 {
                    let i = rowStart + x * 2
                    let word = Int(bytes[i]) | (Int(bytes[i + 1]) << 8)
                    if rgb565 {
                        r = (((word >> 11) & 31) * 255 + 15) / 31
                        g = (((word >> 5) & 63) * 255 + 31) / 63
                        b = ((word & 31) * 255 + 15) / 31
                    } else {
                        r = ((word >> 10) & 31) << 3
                        g = ((word >> 5) & 31) << 3
                        b = (word & 31) << 3
                    }
                    a = 255
                } else if bits == 24 {
                    let i = rowStart + x * 3
                    b = Int(bytes[i])
                    g = Int(bytes[i + 1])
                    r = Int(bytes[i + 2])
                    a = 255
                } else {
                    let i = rowStart + x * 4
                    b = Int(bytes[i])
                    g = Int(bytes[i + 1])
                    r = Int(bytes[i + 2])
                    a = (alphaMode == .explicit || useAutoAlpha) ? Int(bytes[i + 3]) : 255
                }
                let dst = x * 4
                if a == 255 {
                    row[dst] = UInt8(b)
                    row[dst + 1] = UInt8(g)
                    row[dst + 2] = UInt8(r)
                    row[dst + 3] = 255
                } else if a == 0 {
                    row[dst] = 0
                    row[dst + 1] = 0
                    row[dst + 2] = 0
                    row[dst + 3] = 0
                } else {
                    row[dst] = UInt8((b * a + 127) / 255)
                    row[dst + 1] = UInt8((g * a + 127) / 255)
                    row[dst + 2] = UInt8((r * a + 127) / 255)
                    row[dst + 3] = UInt8(a)
                }
            }
            scaler.append(row)
        }
        let isOpaque = alphaMode == .none || (alphaMode == .auto && !useAutoAlpha)
        return (scaler.pixels, isOpaque)
    }

    private func unpack(stream: Range<Int>, isCancelled: () -> Bool) -> [UInt8]? {
        var indices = [UInt8](repeating: 0, count: width * height)
        var x = 0, y = 0, cursor = stream.lowerBound
        while cursor + 2 <= stream.upperBound {
            if isCancelled() { return nil }
            let count = Int(bytes[cursor]), code = Int(bytes[cursor + 1])
            cursor += 2
            if count == 0 && code == 1 { return indices }
            guard y < height else { return nil }
            if count == 0 && code == 0 {
                x = 0
                y += 1
                continue
            }
            if count == 0 && code == 2 {
                guard cursor + 2 <= stream.upperBound else { return nil }
                x += Int(bytes[cursor])
                y += Int(bytes[cursor + 1])
                guard x < width, y < height else { return nil }
                cursor += 2
                continue
            }
            let length = count == 0 ? code : count
            let payload = count == 0 ? (length * bits + 15) / 16 * 2 : 0
            guard length <= width - x, cursor + payload <= stream.upperBound else { return nil }
            let start = (height - 1 - y) * width + x
            for i in 0 ..< length {
                let value = count == 0 ? bytes[cursor + i * bits / 8] : bytes[cursor - 1]
                indices[start + i] = bits == 8 ? value : i.isMultiple(of: 2) ? value >> 4 : value & 15
            }
            x += length
            cursor += payload
        }
        return nil
    }
}
