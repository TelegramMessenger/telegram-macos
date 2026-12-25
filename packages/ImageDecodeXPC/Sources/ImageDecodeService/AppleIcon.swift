import Foundation
import ImageDecodeCore
import ImageDecodeTransport
import ImageDecodeValidation
import PlatformServices

struct AppleIcon {
    static let type = "com.apple.icns"

    private struct SizeKey: Hashable {
        let width: Int
        let height: Int
    }

    private enum Representation {
        case png(width: Int, height: Int, range: Range<Int>, hasAlpha: Bool, header: ImageDecodeFileHeader)
        case argb(width: Int, height: Int, range: Range<Int>)
        case rgb24(width: Int, height: Int, range: Range<Int>, hasZeroPrefix: Bool)
        case mono1(width: Int, height: Int, range: Range<Int>, hasMask: Bool)
        case indexed4(width: Int, height: Int, range: Range<Int>)
        case indexed8(width: Int, height: Int, range: Range<Int>)

        var width: Int {
            switch self {
            case let .png(width, _, _, _, _), let .argb(width, _, _), let .rgb24(width, _, _, _),
                 let .mono1(width, _, _, _), let .indexed4(width, _, _), let .indexed8(width, _, _):
                return width
            }
        }

        var height: Int {
            switch self {
            case let .png(_, height, _, _, _), let .argb(_, height, _), let .rgb24(_, height, _, _),
                 let .mono1(_, height, _, _), let .indexed4(_, height, _), let .indexed8(_, height, _):
                return height
            }
        }
    }

    private static let pngSignature: [UInt8] = [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]
    private static let argbSignature: [UInt8] = [0x41, 0x52, 0x47, 0x42]
    private static let jp2Signature: [UInt8] = [0x00, 0x00, 0x00, 0x0c, 0x6a, 0x50, 0x20, 0x20]
    private static let j2kSignature: [UInt8] = [0xff, 0x4f, 0xff, 0x51]

    private static let palette4: [(UInt8, UInt8, UInt8)] = [
        (0xff, 0xff, 0xff), (0xfc, 0xf3, 0x05), (0xff, 0x64, 0x02), (0xdd, 0x08, 0x06),
        (0xf2, 0x08, 0x84), (0x46, 0x00, 0xa5), (0x00, 0x00, 0xd4), (0x02, 0xab, 0xea),
        (0x1f, 0xb7, 0x14), (0x00, 0x64, 0x11), (0x56, 0x2c, 0x05), (0x90, 0x71, 0x3a),
        (0xc0, 0xc0, 0xc0), (0x80, 0x80, 0x80), (0x40, 0x40, 0x40), (0x00, 0x00, 0x00),
    ]

    private static let ramp8: [UInt8] = [238, 221, 187, 170, 136, 119, 85, 68, 34, 17]

    private let data: Data
    private let frames: [Representation]
    private let alpha8Masks: [SizeKey: Range<Int>]
    private let bit1Masks: [SizeKey: Range<Int>]

    var frameCount: Int { frames.count }

    init?(_ data: Data) {
        guard data.count >= 8 else { return nil }
        let base = data.startIndex
        func word(_ offset: Int) -> Int {
            Int(data[base + offset]) << 24 | Int(data[base + offset + 1]) << 16 |
            Int(data[base + offset + 2]) << 8 | Int(data[base + offset + 3])
        }
        guard word(0) == 0x6963_6e73 else { return nil }
        let total = word(4)
        guard total >= 8, total <= data.count else { return nil }
        var frames: [Representation] = []
        var alpha8Masks: [SizeKey: Range<Int>] = [:]
        var bit1Masks: [SizeKey: Range<Int>] = [:]
        var offset = 8
        var chunks = 0
        let maxChunks = ImageDecodeLimits.maximumFrames * 4
        while offset < total {
            guard chunks < maxChunks, offset + 8 <= total else { return nil }
            chunks += 1
            let tag = word(offset)
            let length = word(offset + 4)
            guard length >= 8, length <= total - offset else { return nil }
            let payloadStart = base + offset + 8
            let payloadEnd = base + offset + length
            let payload = payloadStart ..< payloadEnd
            let byteCount = payload.count
            offset += length
            switch tag {
            case 0x7338_6d6b:
                if byteCount == 16 * 16, alpha8Masks[SizeKey(width: 16, height: 16)] == nil { alpha8Masks[SizeKey(width: 16, height: 16)] = payload }
            case 0x6c38_6d6b:
                if byteCount == 32 * 32, alpha8Masks[SizeKey(width: 32, height: 32)] == nil { alpha8Masks[SizeKey(width: 32, height: 32)] = payload }
            case 0x6838_6d6b:
                if byteCount == 48 * 48, alpha8Masks[SizeKey(width: 48, height: 48)] == nil { alpha8Masks[SizeKey(width: 48, height: 48)] = payload }
            case 0x7438_6d6b:
                if byteCount == 128 * 128, alpha8Masks[SizeKey(width: 128, height: 128)] == nil { alpha8Masks[SizeKey(width: 128, height: 128)] = payload }
            case 0x6963_6d23:
                if byteCount == 48 {
                    let key = SizeKey(width: 16, height: 12)
                    if bit1Masks[key] == nil { bit1Masks[key] = (payloadStart + 24) ..< payloadEnd }
                    frames.append(.mono1(width: 16, height: 12, range: payload, hasMask: true))
                }
            case 0x6963_7323:
                if byteCount == 64 {
                    let key = SizeKey(width: 16, height: 16)
                    if bit1Masks[key] == nil { bit1Masks[key] = (payloadStart + 32) ..< payloadEnd }
                    frames.append(.mono1(width: 16, height: 16, range: payload, hasMask: true))
                }
            case 0x4943_4e23:
                if byteCount == 256 {
                    let key = SizeKey(width: 32, height: 32)
                    if bit1Masks[key] == nil { bit1Masks[key] = (payloadStart + 128) ..< payloadEnd }
                    frames.append(.mono1(width: 32, height: 32, range: payload, hasMask: true))
                }
            case 0x6963_6823:
                if byteCount == 576 {
                    let key = SizeKey(width: 48, height: 48)
                    if bit1Masks[key] == nil { bit1Masks[key] = (payloadStart + 288) ..< payloadEnd }
                    frames.append(.mono1(width: 48, height: 48, range: payload, hasMask: true))
                }
            case 0x4943_4f4e:
                if byteCount == 128 { frames.append(.mono1(width: 32, height: 32, range: payload, hasMask: false)) }
            case 0x6963_6d34:
                if byteCount == 96 { frames.append(.indexed4(width: 16, height: 12, range: payload)) }
            case 0x6963_7334:
                if byteCount == 128 { frames.append(.indexed4(width: 16, height: 16, range: payload)) }
            case 0x6963_6c34:
                if byteCount == 512 { frames.append(.indexed4(width: 32, height: 32, range: payload)) }
            case 0x6963_6834:
                if byteCount == 1152 { frames.append(.indexed4(width: 48, height: 48, range: payload)) }
            case 0x6963_6d38:
                if byteCount == 192 { frames.append(.indexed8(width: 16, height: 12, range: payload)) }
            case 0x6963_7338:
                if byteCount == 256 { frames.append(.indexed8(width: 16, height: 16, range: payload)) }
            case 0x6963_6c38:
                if byteCount == 1024 { frames.append(.indexed8(width: 32, height: 32, range: payload)) }
            case 0x6963_6838:
                if byteCount == 2304 { frames.append(.indexed8(width: 48, height: 48, range: payload)) }
            case 0x6973_3332:
                if Self.validRGB24(data, payload: payload, side: 16, hasZeroPrefix: false) {
                    frames.append(.rgb24(width: 16, height: 16, range: payload, hasZeroPrefix: false))
                }
            case 0x696c_3332:
                if Self.validRGB24(data, payload: payload, side: 32, hasZeroPrefix: false) {
                    frames.append(.rgb24(width: 32, height: 32, range: payload, hasZeroPrefix: false))
                }
            case 0x6968_3332:
                if Self.validRGB24(data, payload: payload, side: 48, hasZeroPrefix: false) {
                    frames.append(.rgb24(width: 48, height: 48, range: payload, hasZeroPrefix: false))
                }
            case 0x6974_3332:
                if Self.validRGB24(data, payload: payload, side: 128, hasZeroPrefix: true) {
                    frames.append(.rgb24(width: 128, height: 128, range: payload, hasZeroPrefix: true))
                }
            case 0x6963_7034, 0x6963_7035, 0x6963_7036, 0x6963_3037, 0x6963_3038, 0x6963_3039,
                 0x6963_3130, 0x6963_3131, 0x6963_3132, 0x6963_3133, 0x6963_3134, 0x6963_3034,
                 0x6963_3035, 0x6963_7362, 0x6963_7342, 0x7362_3234, 0x5342_3234:
                guard byteCount > 0 else { break }
                let slice = data[payload]
                if slice.starts(with: Self.pngSignature) {
                    if let header = ImageDecodeFileHeader(slice), header.kind == .png, !header.isAnimated,
                       header.width * header.height <= PictureDecoder.maximumPixels {
                        frames.append(.png(width: header.width, height: header.height, range: payload, hasAlpha: header.hasAlpha, header: header))
                    }
                } else if slice.starts(with: Self.argbSignature), let side = Self.argbSide(for: tag) {
                    let argbRange = (payloadStart + 4) ..< payloadEnd
                    if argbRange.count >= Self.minimumPackBitsBytes(planes: 4, pixelCount: side * side) {
                        frames.append(.argb(width: side, height: side, range: argbRange))
                    }
                } else if (tag == 0x6963_7034 || tag == 0x6963_7035),
                          !slice.starts(with: Self.jp2Signature), !slice.starts(with: Self.j2kSignature) {
                    let side = tag == 0x6963_7034 ? 16 : 32
                    if Self.validRGB24(data, payload: payload, side: side, hasZeroPrefix: false) {
                        frames.append(.rgb24(width: side, height: side, range: payload, hasZeroPrefix: false))
                    }
                }
            default:
                break
            }
            guard frames.count <= ImageDecodeLimits.maximumFrames else { return nil }
        }
        guard ImageDecodeLimits.validFrameCount(frames.count) else { return nil }
        self.data = data
        self.frames = frames
        self.alpha8Masks = alpha8Masks
        self.bit1Masks = bit1Masks
    }

    func size(of index: Int) -> (width: Int, height: Int)? {
        guard frames.indices.contains(index) else { return nil }
        return (frames[index].width, frames[index].height)
    }

    func hasAlpha(at index: Int) -> Bool {
        guard frames.indices.contains(index) else { return false }
        switch frames[index] {
        case let .png(_, _, _, hasAlpha, _):
            return hasAlpha
        case .argb:
            return true
        case let .rgb24(width, height, _, _):
            let key = SizeKey(width: width, height: height)
            return alpha8Masks[key] != nil || bit1Masks[key] != nil
        case let .mono1(_, _, _, hasMask):
            return hasMask
        case let .indexed4(width, height, _), let .indexed8(width, height, _):
            return bit1Masks[SizeKey(width: width, height: height)] != nil
        }
    }

    func decode(frame index: Int, maximum requested: Int, workingSet: ImageDecodeWorkingSet, isCancelled: () -> Bool) throws -> PlatformImage? {
        guard !isCancelled(), frames.indices.contains(index) else { return nil }
        let representation = frames[index]
        let width = representation.width, height = representation.height
        guard let maximum = ImageDecodeLimits.thumbnailMaximum(width: width, height: height, requested: requested) else { return nil }
        switch representation {
        case let .png(_, _, range, _, header):
            let ratio = min(1, Double(maximum) / Double(max(width, height)))
            let outputBytes = (Int(Double(width) * ratio) + 16) * (Int(Double(height) * ratio) + 16) * 4
            let pixelCount = min(width * height, PictureDecoder.maximumPixels)
            try workingSet.reserve(pixelCount * 20 + range.count * 2 + outputBytes)
            guard !isCancelled() else { return nil }
            var source = [UInt8](data[range])
            header.hideBlocks(in: &source, exceptFirstEXIF: false)
            return PictureDecoder.decode(source, pixelCount: pixelCount, maximumSide: maximum)
        default:
            let side = max(width, height)
            let outputWidth = max(1, width * maximum / side), outputHeight = max(1, height * maximum / side)
            guard ImageDecodeLimits.validOutput(width: outputWidth, height: outputHeight) else { return nil }
            try workingSet.reserve(data.count + width * height * 20 + outputWidth * outputHeight * 4)
            guard let pixels = decodeLegacy(representation, isCancelled: isCancelled), !isCancelled() else { return nil }
            return PlatformImage(width: width, height: height, pixels: pixels)?.resized(width: outputWidth, height: outputHeight)
        }
    }

    private func decodeLegacy(_ representation: Representation, isCancelled: () -> Bool) -> PlatformPixels? {
        switch representation {
        case .png:
            return nil
        case let .argb(width, height, range):
            let pixelCount = width * height
            guard let channels = Self.unpackChannels(data, range: range, planes: 4, planeLength: pixelCount, isCancelled: isCancelled) else { return nil }
            var rgba = [UInt8](repeating: 0, count: pixelCount * 4)
            for i in 0 ..< pixelCount {
                let a = Int(channels[i])
                let p = i * 4
                rgba[p] = UInt8((Int(channels[pixelCount + i]) * a + 127) / 255)
                rgba[p + 1] = UInt8((Int(channels[pixelCount * 2 + i]) * a + 127) / 255)
                rgba[p + 2] = UInt8((Int(channels[pixelCount * 3 + i]) * a + 127) / 255)
                rgba[p + 3] = UInt8(a)
            }
            return PlatformPixels(premultipliedRGBA: Data(rgba))
        case let .rgb24(width, height, range, hasZeroPrefix):
            let pixelCount = width * height
            let key = SizeKey(width: width, height: height)
            let alpha8 = alpha8Masks[key]
            let mask1 = alpha8 == nil ? bit1Masks[key] : nil
            var rgba = [UInt8](repeating: 0, count: pixelCount * 4)
            if range.count == pixelCount * 4 {
                for i in 0 ..< pixelCount {
                    if isCancelled() { return nil }
                    let s = range.lowerBound + i * 4
                    let a = alphaValue(at: i, alpha8: alpha8, mask1: mask1)
                    let p = i * 4
                    rgba[p] = UInt8((Int(data[s + 1]) * a + 127) / 255)
                    rgba[p + 1] = UInt8((Int(data[s + 2]) * a + 127) / 255)
                    rgba[p + 2] = UInt8((Int(data[s + 3]) * a + 127) / 255)
                    rgba[p + 3] = UInt8(a)
                }
                return PlatformPixels(premultipliedRGBA: Data(rgba))
            }
            var stream = range
            if hasZeroPrefix {
                guard stream.count >= 4,
                      data[stream.lowerBound] == 0, data[stream.lowerBound + 1] == 0,
                      data[stream.lowerBound + 2] == 0, data[stream.lowerBound + 3] == 0 else { return nil }
                stream = (stream.lowerBound + 4) ..< stream.upperBound
            }
            guard let channels = Self.unpackChannels(data, range: stream, planes: 3, planeLength: pixelCount, isCancelled: isCancelled) else { return nil }
            for i in 0 ..< pixelCount {
                let a = alphaValue(at: i, alpha8: alpha8, mask1: mask1)
                let p = i * 4
                rgba[p] = UInt8((Int(channels[i]) * a + 127) / 255)
                rgba[p + 1] = UInt8((Int(channels[pixelCount + i]) * a + 127) / 255)
                rgba[p + 2] = UInt8((Int(channels[pixelCount * 2 + i]) * a + 127) / 255)
                rgba[p + 3] = UInt8(a)
            }
            return PlatformPixels(premultipliedRGBA: Data(rgba))
        case let .mono1(width, height, range, hasMask):
            let pixelCount = width * height
            let half = pixelCount / 8
            let maskRange = hasMask ? (range.lowerBound + half) ..< range.upperBound : nil
            var rgba = [UInt8](repeating: 0, count: pixelCount * 4)
            for i in 0 ..< pixelCount {
                let bit = (data[range.lowerBound + i / 8] >> (7 - i % 8)) & 1
                let a = maskRange.map { ((data[$0.lowerBound + i / 8] >> (7 - i % 8)) & 1) == 1 ? 255 : 0 } ?? 255
                let shade: UInt8 = bit == 1 ? 0 : UInt8(a)
                let p = i * 4
                rgba[p] = shade
                rgba[p + 1] = shade
                rgba[p + 2] = shade
                rgba[p + 3] = UInt8(a)
            }
            return PlatformPixels(premultipliedRGBA: Data(rgba))
        case let .indexed4(width, height, range):
            let pixelCount = width * height
            let mask1 = bit1Masks[SizeKey(width: width, height: height)]
            var rgba = [UInt8](repeating: 0, count: pixelCount * 4)
            for i in 0 ..< pixelCount {
                let byte = data[range.lowerBound + i / 2]
                let index = Int(i.isMultiple(of: 2) ? byte >> 4 : byte & 0x0f)
                let color = Self.palette4[index]
                let a = alphaValue(at: i, alpha8: nil, mask1: mask1)
                let p = i * 4
                rgba[p] = UInt8((Int(color.0) * a + 127) / 255)
                rgba[p + 1] = UInt8((Int(color.1) * a + 127) / 255)
                rgba[p + 2] = UInt8((Int(color.2) * a + 127) / 255)
                rgba[p + 3] = UInt8(a)
            }
            return PlatformPixels(premultipliedRGBA: Data(rgba))
        case let .indexed8(width, height, range):
            let pixelCount = width * height
            let mask1 = bit1Masks[SizeKey(width: width, height: height)]
            var rgba = [UInt8](repeating: 0, count: pixelCount * 4)
            for i in 0 ..< pixelCount {
                let color = Self.color8(data[range.lowerBound + i])
                let a = alphaValue(at: i, alpha8: nil, mask1: mask1)
                let p = i * 4
                rgba[p] = UInt8((Int(color.0) * a + 127) / 255)
                rgba[p + 1] = UInt8((Int(color.1) * a + 127) / 255)
                rgba[p + 2] = UInt8((Int(color.2) * a + 127) / 255)
                rgba[p + 3] = UInt8(a)
            }
            return PlatformPixels(premultipliedRGBA: Data(rgba))
        }
    }

    private func alphaValue(at index: Int, alpha8: Range<Int>?, mask1: Range<Int>?) -> Int {
        if let alpha8 {
            return Int(data[alpha8.lowerBound + index])
        }
        if let mask1 {
            return ((data[mask1.lowerBound + index / 8] >> (7 - index % 8)) & 1) == 1 ? 255 : 0
        }
        return 255
    }

    private static func minimumPackBitsBytes(planes: Int, pixelCount: Int) -> Int {
        planes * ((pixelCount + 129) / 130) * 2
    }

    private static func validRGB24(_ data: Data, payload: Range<Int>, side: Int, hasZeroPrefix: Bool) -> Bool {
        let pixelCount = side * side
        if payload.count == pixelCount * 4 { return true }
        let minBytes = minimumPackBitsBytes(planes: 3, pixelCount: pixelCount)
        if hasZeroPrefix {
            guard payload.count >= 4 + minBytes,
                  data[payload.lowerBound] == 0, data[payload.lowerBound + 1] == 0,
                  data[payload.lowerBound + 2] == 0, data[payload.lowerBound + 3] == 0 else { return false }
            return true
        }
        return payload.count >= minBytes
    }

    private static func argbSide(for tag: Int) -> Int? {
        switch tag {
        case 0x6963_3034, 0x6963_7034: return 16
        case 0x6963_7362: return 18
        case 0x7362_3234: return 24
        case 0x6963_3035, 0x6963_7035: return 32
        default: return nil
        }
    }

    private static func color8(_ index: UInt8) -> (UInt8, UInt8, UInt8) {
        let value = Int(index)
        if value < 215 {
            let r = UInt8((5 - value / 36) * 51)
            let g = UInt8((5 - (value / 6) % 6) * 51)
            let b = UInt8((5 - value % 6) * 51)
            return (r, g, b)
        }
        if value < 225 { return (ramp8[value - 215], 0, 0) }
        if value < 235 { return (0, ramp8[value - 225], 0) }
        if value < 245 { return (0, 0, ramp8[value - 235]) }
        if value < 255 {
            let gray = ramp8[value - 245]
            return (gray, gray, gray)
        }
        return (0, 0, 0)
    }

    private static func unpackChannels(_ bytes: Data, range: Range<Int>, planes: Int, planeLength: Int, isCancelled: () -> Bool) -> [UInt8]? {
        var output = [UInt8]()
        output.reserveCapacity(planes * planeLength)
        var cursor = range.lowerBound
        for _ in 0 ..< planes {
            var remaining = planeLength
            while remaining > 0 {
                if isCancelled() { return nil }
                guard cursor < range.upperBound else { return nil }
                let control = Int(bytes[cursor])
                cursor += 1
                if control < 128 {
                    let count = control + 1
                    guard count <= remaining, cursor + count <= range.upperBound else { return nil }
                    output.append(contentsOf: bytes[cursor ..< cursor + count])
                    cursor += count
                    remaining -= count
                } else {
                    let count = control - 125
                    guard count <= remaining, cursor < range.upperBound else { return nil }
                    output.append(contentsOf: repeatElement(bytes[cursor], count: count))
                    cursor += 1
                    remaining -= count
                }
            }
        }
        return cursor == range.upperBound ? output : nil
    }
}
