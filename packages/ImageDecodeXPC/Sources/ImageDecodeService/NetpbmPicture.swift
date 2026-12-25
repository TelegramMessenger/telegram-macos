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
        guard let parsedWidth = Self.nextSample(header, cursor: &cursor, maxval: .max),
              let parsedHeight = Self.nextSample(header, cursor: &cursor, maxval: .max),
              PictureDecoder.validDimensions(width: parsedWidth, height: parsedHeight) else { return nil }
        width = parsedWidth
        height = parsedHeight
        if kind == 1 || kind == 4 {
            maxval = 1
        } else {
            guard let parsedMax = Self.nextSample(header, cursor: &cursor, maxval: .max),
                  (1 ... 65535).contains(parsedMax) else { return nil }
            maxval = parsedMax
        }
        if kind >= 4 {
            guard cursor < header.count, Self.isSpace(header[cursor]) else { return nil }
            cursor += 1
            guard let required = Self.binaryByteCount(kind: kind, width: width, height: height, maxval: maxval),
                  data.count - cursor >= required else { return nil }
        } else {
            guard cursor < data.count else { return nil }
        }
        dataOffset = cursor
        self.data = data
    }

    func decode(maximum requested: Int, workingSet: ImageDecodeWorkingSet, isCancelled: () -> Bool) throws -> PlatformImage? {
        try PictureDecoder.decodeThumbnail(width: width, height: height, dataBytes: data.count, requested: requested, workingSet: workingSet, isCancelled: isCancelled) {
            pixels(isCancelled: isCancelled)
        }
    }

    private func pixels(isCancelled: () -> Bool) -> PlatformPixels? {
        let bytes = [UInt8](data)
        var rgba = [UInt8](repeating: 255, count: width * height * 4)
        var cursor = dataOffset
        let rowBytes = (width + 7) / 8
        let wide = maxval > 255
        let stride = wide ? 2 : 1
        func readBinary(_ at: Int) -> Int {
            wide ? (Int(bytes[at]) << 8) | Int(bytes[at + 1]) : Int(bytes[at])
        }
        for y in 0 ..< height {
            if isCancelled() { return nil }
            for x in 0 ..< width {
                let p = (y * width + x) * 4
                let r: UInt8, g: UInt8, b: UInt8
                switch kind {
                case 1, 4:
                    let bit: UInt8
                    if kind == 1 {
                        guard let next = Self.nextBit(bytes, cursor: &cursor) else { return nil }
                        bit = next
                    } else {
                        bit = (bytes[dataOffset + y * rowBytes + x / 8] >> (7 - x % 8)) & 1
                    }
                    let gray: UInt8 = bit == 0 ? 255 : 0
                    (r, g, b) = (gray, gray, gray)
                case 2, 5:
                    let raw: Int
                    if kind == 2 {
                        guard let next = Self.nextSample(bytes, cursor: &cursor, maxval: maxval) else { return nil }
                        raw = next
                    } else {
                        raw = readBinary(cursor)
                        guard raw <= maxval else { return nil }
                        cursor += stride
                    }
                    let gray = Self.scale(raw, maxval: maxval)
                    (r, g, b) = (gray, gray, gray)
                case 3, 6:
                    let rv: Int, gv: Int, bv: Int
                    if kind == 3 {
                        guard let nr = Self.nextSample(bytes, cursor: &cursor, maxval: maxval),
                              let ng = Self.nextSample(bytes, cursor: &cursor, maxval: maxval),
                              let nb = Self.nextSample(bytes, cursor: &cursor, maxval: maxval) else { return nil }
                        (rv, gv, bv) = (nr, ng, nb)
                    } else {
                        rv = readBinary(cursor)
                        gv = readBinary(cursor + stride)
                        bv = readBinary(cursor + stride * 2)
                        guard rv <= maxval, gv <= maxval, bv <= maxval else { return nil }
                        cursor += stride * 3
                    }
                    (r, g, b) = (Self.scale(rv, maxval: maxval), Self.scale(gv, maxval: maxval), Self.scale(bv, maxval: maxval))
                default:
                    return nil
                }
                (rgba[p], rgba[p + 1], rgba[p + 2]) = (r, g, b)
            }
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
