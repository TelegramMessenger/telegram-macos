import Foundation
import ImageDecodeCore
import ImageDecodeTransport
import PlatformServices

struct NetpbmPicture {
    static let type = "public.pbm"
    private static let maximumHeaderBytes = 65536

    let width: Int
    let height: Int
    private let kind: Int
    private let maxval: Int
    private let dataOffset: Int
    private let data: Data

    static func hasHeader(_ data: Data) -> Bool {
        let prefix = Array(data.prefix(3))
        guard prefix.count >= 3, prefix[0] == 0x50, (0x31 ... 0x36).contains(prefix[1]) else { return false }
        return isSpace(prefix[2]) || prefix[2] == 0x23
    }

    init?(_ data: Data) {
        let header = Array(data.prefix(Self.maximumHeaderBytes))
        guard header.count >= 3, header[0] == 0x50, (0x31 ... 0x36).contains(header[1]),
              Self.isSpace(header[2]) || header[2] == 0x23 else { return nil }
        kind = Int(header[1] - 0x30)
        var cursor = 2
        func skip() -> Bool {
            while cursor < header.count {
                let byte = header[cursor]
                if Self.isSpace(byte) {
                    cursor += 1
                } else if byte == 0x23 {
                    cursor += 1
                    while cursor < header.count && header[cursor] != 0x0a && header[cursor] != 0x0d { cursor += 1 }
                } else {
                    return true
                }
            }
            return false
        }
        func readInt() -> Int? {
            guard skip() else { return nil }
            var value = 0
            var digits = 0
            while cursor < header.count {
                let byte = header[cursor]
                guard (0x30 ... 0x39).contains(byte) else { break }
                let (times, ov1) = value.multipliedReportingOverflow(by: 10)
                let (next, ov2) = times.addingReportingOverflow(Int(byte - 0x30))
                guard !ov1, !ov2 else { return nil }
                value = next
                digits += 1
                cursor += 1
            }
            return digits > 0 ? value : nil
        }
        guard let parsedWidth = readInt(), let parsedHeight = readInt() else { return nil }
        let (pixelCount, pixelOverflow) = parsedWidth.multipliedReportingOverflow(by: parsedHeight)
        guard !pixelOverflow, ImageDecodeLimits.validSource(width: parsedWidth, height: parsedHeight),
              pixelCount <= PictureDecoder.maximumPixels else { return nil }
        width = parsedWidth
        height = parsedHeight
        if kind == 1 || kind == 4 {
            maxval = 1
        } else {
            guard let parsedMax = readInt(), (1 ... 65535).contains(parsedMax) else { return nil }
            maxval = parsedMax
        }
        if kind >= 4 {
            guard cursor < header.count, Self.isSpace(header[cursor]) else { return nil }
            cursor += 1
            let remaining = data.count - cursor
            guard let required = Self.binaryByteCount(kind: kind, width: width, height: height, maxval: maxval),
                  remaining >= required else { return nil }
        } else {
            guard cursor < data.count else { return nil }
        }
        dataOffset = cursor
        self.data = data
    }

    func decode(maximum requested: Int, workingSet: ImageDecodeWorkingSet, isCancelled: () -> Bool) throws -> PlatformImage? {
        guard !isCancelled(), let maximum = ImageDecodeLimits.thumbnailMaximum(width: width, height: height, requested: requested) else { return nil }
        let side = max(width, height)
        let outputWidth = max(1, Int(Int64(width) * Int64(maximum) / Int64(side)))
        let outputHeight = max(1, Int(Int64(height) * Int64(maximum) / Int64(side)))
        guard ImageDecodeLimits.validOutput(width: outputWidth, height: outputHeight) else { return nil }
        let (srcBytes, o1) = (width * height).multipliedReportingOverflow(by: 20)
        let (dstBytes, o2) = (outputWidth * outputHeight).multipliedReportingOverflow(by: 4)
        let (t1, o3) = data.count.addingReportingOverflow(srcBytes)
        let (total, o4) = t1.addingReportingOverflow(dstBytes)
        guard !o1, !o2, !o3, !o4 else { return nil }
        try workingSet.reserve(total)
        guard let pixels = pixels(isCancelled: isCancelled), !isCancelled() else { return nil }
        return PlatformImage(width: width, height: height, pixels: pixels)?.resized(width: outputWidth, height: outputHeight)
    }

    private func pixels(isCancelled: () -> Bool) -> PlatformPixels? {
        let bytes = [UInt8](data)
        var rgba = [UInt8](repeating: 255, count: width * height * 4)
        var cursor = dataOffset
        switch kind {
        case 1:
            for y in 0 ..< height {
                if isCancelled() { return nil }
                for x in 0 ..< width {
                    guard let bit = Self.nextBit(bytes, cursor: &cursor) else { return nil }
                    let gray: UInt8 = bit == 0 ? 255 : 0
                    let p = (y * width + x) * 4
                    rgba[p] = gray
                    rgba[p + 1] = gray
                    rgba[p + 2] = gray
                }
            }
        case 2:
            for y in 0 ..< height {
                if isCancelled() { return nil }
                for x in 0 ..< width {
                    guard let raw = Self.nextSample(bytes, cursor: &cursor, maxval: maxval) else { return nil }
                    let gray = Self.scale(raw, maxval: maxval)
                    let p = (y * width + x) * 4
                    rgba[p] = gray
                    rgba[p + 1] = gray
                    rgba[p + 2] = gray
                }
            }
        case 3:
            for y in 0 ..< height {
                if isCancelled() { return nil }
                for x in 0 ..< width {
                    guard let r = Self.nextSample(bytes, cursor: &cursor, maxval: maxval),
                          let g = Self.nextSample(bytes, cursor: &cursor, maxval: maxval),
                          let b = Self.nextSample(bytes, cursor: &cursor, maxval: maxval) else { return nil }
                    let p = (y * width + x) * 4
                    rgba[p] = Self.scale(r, maxval: maxval)
                    rgba[p + 1] = Self.scale(g, maxval: maxval)
                    rgba[p + 2] = Self.scale(b, maxval: maxval)
                }
            }
        case 4:
            let rowBytes = (width + 7) / 8
            for y in 0 ..< height {
                if isCancelled() { return nil }
                let row = dataOffset + y * rowBytes
                for x in 0 ..< width {
                    let bit = (bytes[row + x / 8] >> (7 - x % 8)) & 1
                    let gray: UInt8 = bit == 0 ? 255 : 0
                    let p = (y * width + x) * 4
                    rgba[p] = gray
                    rgba[p + 1] = gray
                    rgba[p + 2] = gray
                }
            }
        case 5:
            let wide = maxval > 255
            for y in 0 ..< height {
                if isCancelled() { return nil }
                for x in 0 ..< width {
                    let raw = wide ? (Int(bytes[cursor]) << 8) | Int(bytes[cursor + 1]) : Int(bytes[cursor])
                    guard raw <= maxval else { return nil }
                    cursor += wide ? 2 : 1
                    let gray = Self.scale(raw, maxval: maxval)
                    let p = (y * width + x) * 4
                    rgba[p] = gray
                    rgba[p + 1] = gray
                    rgba[p + 2] = gray
                }
            }
        case 6:
            let wide = maxval > 255
            let stride = wide ? 2 : 1
            for y in 0 ..< height {
                if isCancelled() { return nil }
                for x in 0 ..< width {
                    let r = wide ? (Int(bytes[cursor]) << 8) | Int(bytes[cursor + 1]) : Int(bytes[cursor])
                    let g = wide ? (Int(bytes[cursor + stride]) << 8) | Int(bytes[cursor + stride + 1]) : Int(bytes[cursor + 1])
                    let b = wide ? (Int(bytes[cursor + stride * 2]) << 8) | Int(bytes[cursor + stride * 2 + 1]) : Int(bytes[cursor + 2])
                    guard r <= maxval, g <= maxval, b <= maxval else { return nil }
                    cursor += stride * 3
                    let p = (y * width + x) * 4
                    rgba[p] = Self.scale(r, maxval: maxval)
                    rgba[p + 1] = Self.scale(g, maxval: maxval)
                    rgba[p + 2] = Self.scale(b, maxval: maxval)
                }
            }
        default:
            return nil
        }
        return PlatformPixels(premultipliedRGBA: Data(rgba))
    }

    private static func isSpace(_ byte: UInt8) -> Bool {
        return byte == 0x20 || byte == 0x09 || byte == 0x0a || byte == 0x0d || byte == 0x0b || byte == 0x0c
    }

    private static func scale(_ value: Int, maxval: Int) -> UInt8 {
        if maxval == 255 { return UInt8(value) }
        return UInt8((value * 255 + maxval / 2) / maxval)
    }

    private static func binaryByteCount(kind: Int, width: Int, height: Int, maxval: Int) -> Int? {
        let rowBytes: Int
        let overflow: Bool
        switch kind {
        case 4:
            (rowBytes, overflow) = ((width + 7) / 8, false)
        case 5:
            (rowBytes, overflow) = width.multipliedReportingOverflow(by: maxval > 255 ? 2 : 1)
        case 6:
            let (samples, o1) = width.multipliedReportingOverflow(by: 3)
            let (bytes, o2) = samples.multipliedReportingOverflow(by: maxval > 255 ? 2 : 1)
            (rowBytes, overflow) = (bytes, o1 || o2)
        default:
            return nil
        }
        guard !overflow else { return nil }
        let (total, totalOverflow) = rowBytes.multipliedReportingOverflow(by: height)
        return totalOverflow ? nil : total
    }

    private static func skipASCII(_ bytes: [UInt8], cursor: inout Int) -> Bool {
        while cursor < bytes.count {
            let byte = bytes[cursor]
            if isSpace(byte) {
                cursor += 1
            } else if byte == 0x23 {
                cursor += 1
                while cursor < bytes.count && bytes[cursor] != 0x0a && bytes[cursor] != 0x0d { cursor += 1 }
            } else {
                return true
            }
        }
        return false
    }

    private static func nextBit(_ bytes: [UInt8], cursor: inout Int) -> UInt8? {
        guard skipASCII(bytes, cursor: &cursor) else { return nil }
        let byte = bytes[cursor]
        guard byte == 0x30 || byte == 0x31 else { return nil }
        cursor += 1
        return byte - 0x30
    }

    private static func nextSample(_ bytes: [UInt8], cursor: inout Int, maxval: Int) -> Int? {
        guard skipASCII(bytes, cursor: &cursor) else { return nil }
        var value = 0
        var digits = 0
        while cursor < bytes.count {
            let byte = bytes[cursor]
            guard (0x30 ... 0x39).contains(byte) else { break }
            let (times, ov1) = value.multipliedReportingOverflow(by: 10)
            let (next, ov2) = times.addingReportingOverflow(Int(byte - 0x30))
            guard !ov1, !ov2, next <= maxval else { return nil }
            value = next
            digits += 1
            cursor += 1
        }
        return digits > 0 ? value : nil
    }
}
