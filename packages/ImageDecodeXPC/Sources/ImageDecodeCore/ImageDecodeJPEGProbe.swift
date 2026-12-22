import Foundation
import ImageDecodeValidation

public struct ImageDecodeJPEGProbe: Equatable {
    public let width: Int
    public let height: Int
    public let bitsPerComponent: Int
    public let componentCount: Int
    public let orientation: Int
    public let isProgressive: Bool
    public let isLossless: Bool

    public init?(data: Data, allowPartial: Bool = false) {
        guard data.count >= 4, data.count <= ImageDecodeLimits.maximumInputBytes else { return nil }
        let bytes = [UInt8](data)
        guard bytes[0] == 0xff, bytes[1] == 0xd8 else { return nil }
        var offset = 2
        var foundSOF = false
        var width = 0
        var height = 0
        var bitsPerComponent = 0
        var componentCount = 0
        var orientation = 1
        var isProgressive = false
        var isLossless = false
        var sawSOS = false
        var sawEOI = false

        func readUInt16(_ at: Int) -> Int? {
            guard at + 1 < bytes.count else { return nil }
            return Int(bytes[at]) << 8 | Int(bytes[at + 1])
        }

        while offset < bytes.count {
            while offset < bytes.count, bytes[offset] != 0xff {
                if !sawSOS { return nil }
                offset += 1
            }
            while offset < bytes.count, bytes[offset] == 0xff {
                offset += 1
            }
            guard offset < bytes.count else { break }
            let marker = bytes[offset]
            offset += 1
            if marker == 0x00 || (marker >= 0xd0 && marker <= 0xd7) || marker == 0x01 {
                continue
            }
            if marker == 0xd9 {
                sawEOI = true
                break
            }
            if marker == 0xd8 {
                return nil
            }
            guard let segmentLength = readUInt16(offset), segmentLength >= 2, offset + segmentLength <= bytes.count else {
                return nil
            }
            let payloadStart = offset + 2
            let payloadLength = segmentLength - 2
            offset += segmentLength

            if marker == 0xe1, payloadLength >= 14, !foundSOF {
                if let exifOrientation = Self.parseEXIFOrientation(bytes: bytes, start: payloadStart, length: payloadLength) {
                    orientation = exifOrientation
                }
            } else if marker >= 0xc0 && marker <= 0xcf && marker != 0xc4 && marker != 0xc8 && marker != 0xcc {
                guard payloadLength >= 6 else { return nil }
                let precision = Int(bytes[payloadStart])
                guard let sofHeight = readUInt16(payloadStart + 1),
                      let sofWidth = readUInt16(payloadStart + 3) else { return nil }
                let components = Int(bytes[payloadStart + 5])
                guard payloadLength == 6 + components * 3,
                      (1 ... 32).contains(precision),
                      (1 ... 4).contains(components),
                      ImageDecodeLimits.validSource(width: sofWidth, height: sofHeight) else { return nil }
                foundSOF = true
                width = sofWidth
                height = sofHeight
                bitsPerComponent = precision
                componentCount = components
                isProgressive = [0xc2, 0xc6, 0xca, 0xce].contains(marker)
                isLossless = [0xc3, 0xc7, 0xcb, 0xcf].contains(marker)
            } else if marker == 0xda {
                guard foundSOF else { return nil }
                sawSOS = true
                while offset < bytes.count {
                    if bytes[offset] == 0xff {
                        var nextIndex = offset + 1
                        while nextIndex < bytes.count && bytes[nextIndex] == 0xff {
                            nextIndex += 1
                        }
                        guard nextIndex < bytes.count else {
                            offset = bytes.count
                            break
                        }
                        let nextMarker = bytes[nextIndex]
                        if nextMarker == 0x00 || (nextMarker >= 0xd0 && nextMarker <= 0xd7) {
                            offset = nextIndex + 1
                            continue
                        }
                        offset = nextIndex - 1
                        break
                    }
                    offset += 1
                }
                if allowPartial {
                    break
                }
            }
        }

        guard foundSOF else { return nil }
        if !allowPartial {
            guard sawSOS, sawEOI else { return nil }
        }
        self.width = width
        self.height = height
        self.bitsPerComponent = bitsPerComponent
        self.componentCount = componentCount
        self.orientation = orientation
        self.isProgressive = isProgressive
        self.isLossless = isLossless
    }

    private static func parseEXIFOrientation(bytes: [UInt8], start: Int, length: Int) -> Int? {
        guard length >= 14,
              bytes[start] == 0x45, bytes[start + 1] == 0x78, bytes[start + 2] == 0x69,
              bytes[start + 3] == 0x66, bytes[start + 4] == 0x00, bytes[start + 5] == 0x00 else {
            return nil
        }
        let tiffStart = start + 6
        let tiffLength = length - 6
        guard tiffLength >= 8 else { return nil }
        let littleEndian: Bool
        if bytes[tiffStart] == 0x49 && bytes[tiffStart + 1] == 0x49 {
            littleEndian = true
        } else if bytes[tiffStart] == 0x4d && bytes[tiffStart + 1] == 0x4d {
            littleEndian = false
        } else {
            return nil
        }
        func u16(_ rel: Int) -> Int? {
            guard rel >= 0, rel + 2 <= tiffLength else { return nil }
            let a = Int(bytes[tiffStart + rel]), b = Int(bytes[tiffStart + rel + 1])
            return littleEndian ? (a | (b << 8)) : ((a << 8) | b)
        }
        func u32(_ rel: Int) -> Int? {
            guard rel >= 0, rel + 4 <= tiffLength else { return nil }
            let b0 = UInt32(bytes[tiffStart + rel]), b1 = UInt32(bytes[tiffStart + rel + 1])
            let b2 = UInt32(bytes[tiffStart + rel + 2]), b3 = UInt32(bytes[tiffStart + rel + 3])
            let value = littleEndian ? (b0 | (b1 << 8) | (b2 << 16) | (b3 << 24)) : ((b0 << 24) | (b1 << 16) | (b2 << 8) | b3)
            return Int(exactly: value)
        }
        guard u16(2) == 42, let ifdOffset = u32(4), ifdOffset >= 8, let count = u16(ifdOffset) else { return nil }
        let cappedCount = min(count, 128)
        for index in 0 ..< cappedCount {
            let entryOffset = ifdOffset + 2 + index * 12
            guard entryOffset + 12 <= tiffLength else { break }
            if u16(entryOffset) == 0x0112, u16(entryOffset + 2) == 3, u32(entryOffset + 4) == 1,
               let value = u16(entryOffset + 8), (1 ... 8).contains(value) {
                return value
            }
        }
        return nil
    }
}
