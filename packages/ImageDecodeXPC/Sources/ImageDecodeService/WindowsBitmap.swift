import Foundation
import ImageDecodeCore
import ImageDecodeTransport
import PlatformServices

struct WindowsBitmap {
    static let type = "com.microsoft.bmp"
    let width, height: Int
    let hasAlpha: Bool
    private let data: Data
    private let bits, offset, rowBytes, palette, colors: Int
    private let topDown, rgb565: Bool
    private let compressed: Range<Int>?

    init?(_ data: Data) {
        let header = Array(data.prefix(138))
        func word(_ i: Int) -> Int { Int(header[i]) | Int(header[i + 1]) << 8 }
        func dword(_ i: Int) -> Int { word(i) | word(i + 2) << 16 }
        guard header.count >= 54, word(0) == 0x4d42, dword(6) == 0, word(26) == 1 else { return nil }
        let info = dword(14), compression = dword(30), fileSize = dword(2)
        guard [40, 108, 124].contains(info), header.count >= 14 + info, fileSize <= data.count else { return nil }
        if info >= 108 {
            guard [0, 0x73524742, 0x57696e20].contains(dword(70)) else { return nil }
            if info == 124, dword(126) != 0 || dword(130) != 0 { return nil }
        }
        let signedHeight = Int(Int32(truncatingIfNeeded: dword(22)))
        width = dword(18)
        height = abs(signedHeight)
        topDown = signedHeight < 0
        guard ImageDecodeLimits.validSource(width: width, height: height), width * height <= PictureDecoder.maximumPixels else { return nil }
        bits = word(28)
        let rle = (compression == 1 && bits == 8) || (compression == 2 && bits == 4)
        if compression == 3 {
            guard header.count >= 66 else { return nil }
            let masks = [dword(54), dword(58), dword(62)]
            guard bits == 16 && masks == [0xf800, 0x07e0, 0x001f] || bits == 32 && masks == [0xff0000, 0xff00, 0xff] else { return nil }
            let alpha = info >= 108 ? dword(66) : 0
            guard alpha == 0 || bits == 32 && alpha == 0xff000000 else { return nil }
            hasAlpha = alpha != 0
        } else {
            guard compression == 0 || rle, [1, 4, 8, 16, 24, 32].contains(bits) else { return nil }
            hasAlpha = false
        }
        rgb565 = bits == 16 && compression == 3
        palette = 14 + info + (info == 40 && compression == 3 ? 12 : 0)
        let maximumColors = bits <= 8 ? 1 << bits : 0
        colors = dword(46) == 0 ? maximumColors : dword(46)
        offset = dword(10)
        rowBytes = (width * bits + 31) / 32 * 4
        let size = dword(34)
        guard colors <= maximumColors, offset >= palette + colors * 4 else { return nil }
        if rle {
            guard !topDown, size > 0, size <= fileSize - offset else { return nil }
            compressed = offset ..< offset + size
        } else {
            guard rowBytes * height <= fileSize - offset, size == 0 || size == rowBytes * height else { return nil }
            compressed = nil
        }
        self.data = data
    }

    func decode(maximum requested: Int, workingSet: ImageDecodeWorkingSet, isCancelled: () -> Bool) throws -> PlatformImage? {
        guard !isCancelled(), let maximum = ImageDecodeLimits.thumbnailMaximum(width: width, height: height, requested: requested) else { return nil }
        let side = max(width, height)
        let outputWidth = max(1, width * maximum / side), outputHeight = max(1, height * maximum / side)
        guard ImageDecodeLimits.validOutput(width: outputWidth, height: outputHeight) else { return nil }
        let scratch = compressed == nil ? 0 : width * height
        try workingSet.reserve(data.count * 2 + width * height * 20 + outputWidth * outputHeight * 4 + scratch)
        guard let pixels = pixels(isCancelled: isCancelled), !isCancelled() else { return nil }
        return PlatformImage(width: width, height: height, pixels: pixels)?.resized(width: outputWidth, height: outputHeight)
    }

    private func unpack(_ bytes: [UInt8], stream: Range<Int>, isCancelled: () -> Bool) -> [UInt8]? {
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

    private func pixels(isCancelled: () -> Bool) -> PlatformPixels? {
        let bytes = [UInt8](data)
        var indices: [UInt8]?
        if let compressed {
            indices = unpack(bytes, stream: compressed, isCancelled: isCancelled)
            guard indices != nil else { return nil }
        }
        var rgba = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0 ..< height {
            if isCancelled() { return nil }
            let row = offset + (topDown ? y : height - 1 - y) * rowBytes
            for x in 0 ..< width {
                var i = row + x * bits / 8
                let p = (y * width + x) * 4
                if bits <= 8 {
                    let index: Int
                    if let indices {
                        index = Int(indices[y * width + x])
                    } else {
                        index = (Int(bytes[i]) >> (8 - bits - x * bits % 8)) & ((1 << bits) - 1)
                    }
                    guard index < colors else { return nil }
                    i = palette + index * 4
                } else if bits == 16 {
                    let value = Int(bytes[i]) | Int(bytes[i + 1]) << 8
                    if rgb565 {
                        rgba[p] = UInt8(((value >> 11) * 255 + 15) / 31)
                        rgba[p + 1] = UInt8(((value >> 5 & 63) * 255 + 31) / 63)
                        rgba[p + 2] = UInt8(((value & 31) * 255 + 15) / 31)
                    } else {
                        rgba[p] = UInt8((value >> 10 & 31) << 3)
                        rgba[p + 1] = UInt8((value >> 5 & 31) << 3)
                        rgba[p + 2] = UInt8((value & 31) << 3)
                    }
                    continue
                }
                let alpha = hasAlpha ? Int(bytes[i + 3]) : 255
                rgba[p] = UInt8((Int(bytes[i + 2]) * alpha + 127) / 255)
                rgba[p + 1] = UInt8((Int(bytes[i + 1]) * alpha + 127) / 255)
                rgba[p + 2] = UInt8((Int(bytes[i]) * alpha + 127) / 255)
                rgba[p + 3] = UInt8(alpha)
            }
        }
        return PlatformPixels(premultipliedRGBA: Data(rgba))
    }
}
