import BoundedInflateNative
import Foundation
import ImageDecodeCore
import ImageDecodeValidation
import PlatformServices

struct AnimatedPNG {
    private struct Frame {
        let x, y, width, height: Int
        let delay: Double
        let disposal, blend: UInt8
        var parts: [Range<Int>] = []
    }

    private static let signature: [UInt8] = [137, 80, 78, 71, 13, 10, 26, 10]
    private static let ihdr = 0x49484452, idat = 0x49444154, iend = 0x49454e44
    private static let actl = 0x6163544c, fctl = 0x6663544c, fdat = 0x66644154
    private let bytes: [UInt8]
    private let width, height: Int
    private var shared: [UInt8] = []
    private var profile: Range<Int>?
    private var frames: [Frame] = []

    var count: Int { frames.count }
    func delay(_ index: Int) -> Double { frames[index].delay }

    static func hasAnimation(_ data: Data, isCancelled: () -> Bool) throws -> Bool {
        guard data.starts(with: signature) else { return false }
        func number(_ i: Int) -> Int {
            let at = data.startIndex + i
            return Int(data[at]) << 24 | Int(data[at + 1]) << 16 | Int(data[at + 2]) << 8 | Int(data[at + 3])
        }
        var position = 8, chunks = 0, pixels = 0, controls = 0
        let pixelLimit = 4 * PictureDecoder.maximumPixels
        var animated = false, reachedData = false
        while position + 12 <= data.count {
            if isCancelled() { throw ImageDecodeWorkingSet.Failure.limit }
            let size = number(position), type = number(position + 4)
            if type == idat {
                if !animated { return false }
                reachedData = true
            }
            if type == iend && !reachedData { throw ImageDecodeWorkingSet.Failure.limit }
            chunks += 1
            if type == actl { animated = true }
            if type == fctl, size >= 12, position + 20 <= data.count {
                let w = number(position + 12), h = number(position + 16)
                controls += 1
                pixels = max(w, h) <= ImageDecodeLimits.maximumSide ? pixels + w * h : pixelLimit + 1
            }
            if animated {
                guard chunks <= 65536, controls <= ImageDecodeLimits.maximumFrames, pixels <= pixelLimit else { throw ImageDecodeWorkingSet.Failure.limit }
                if type == actl, size >= 4, number(position + 8) > ImageDecodeLimits.maximumFrames {
                    throw ImageDecodeWorkingSet.Failure.limit
                }
            }
            if type == iend { break }
            position += size + 12
        }
        return animated
    }

    init?(_ data: Data, header: ImageDecodeFileHeader, isCancelled: () -> Bool) throws {
        let input = [UInt8](data)
        guard input.count >= 33 else { return nil }
        let depth = Int(input[24]), color = input[25]
        switch color {
        case 0: guard [1, 2, 4, 8, 16].contains(depth) else { return nil }
        case 2, 4, 6: guard depth == 8 || depth == 16 else { return nil }
        case 3: guard [1, 2, 4, 8].contains(depth) else { return nil }
        default: return nil
        }
        guard input[26] == 0, input[27] == 0, input[28] <= 1 else { return nil }
        bytes = input
        width = header.width
        height = header.height
        func word(_ i: Int) -> Int { Int(input[i]) << 8 | Int(input[i + 1]) }
        func number(_ i: Int) -> Int { word(i) << 16 | word(i + 2) }
        var position = 8, declared = 0, sequence = 0
        var sawImage = false, endedImage = false, firstIsDefault = false, palette = 0, transparency = false
        var imageBytes = 0, sawProfile = false
        while position + 12 <= input.count {
            if isCancelled() { throw ImageDecodeWorkingSet.Failure.limit }
            let size = number(position), type = number(position + 4), start = position + 8, end = start + size
            guard end + 4 <= input.count else { return nil }
            var crc = PlatformCRC32()
            for i in stride(from: start - 4, to: end, by: 65536) {
                if isCancelled() { throw ImageDecodeWorkingSet.Failure.limit }
                crc.update(Array(input[i ..< min(i + 65536, end)]))
            }
            guard Int(crc.value) == number(end) else { return nil }
            if sawImage && type != Self.idat { endedImage = true }
            switch type {
            case Self.ihdr:
                guard position == 8, size == 13 else { return nil }
            case Self.actl:
                guard size == 8, declared == 0, !sawImage, ImageDecodeLimits.validFrameCount(number(start)), number(start + 4) <= Int32.max else { return nil }
                declared = number(start)
            case Self.fctl:
                guard size == 26, frames.count < max(1, declared), number(start) == sequence, frames.last?.parts.isEmpty != true else { return nil }
                let w = number(start + 4), h = number(start + 8), x = number(start + 12), y = number(start + 16)
                let numerator = word(start + 20), denominator = word(start + 22)
                let disposal = input[start + 24], blend = input[start + 25]
                guard w > 0, h > 0, x + w <= width, y + h <= height, disposal <= 2, blend <= 1 else { return nil }
                if !sawImage {
                    guard w == width, h == height else { return nil }
                    firstIsDefault = true
                }
                let delay = Double(numerator) / Double(denominator == 0 ? 100 : denominator)
                frames.append(Frame(x: x, y: y, width: w, height: h, delay: delay, disposal: disposal, blend: blend))
                sequence += 1
            case Self.idat:
                guard !endedImage, declared > 0, color != 3 || palette > 0 else { return nil }
                sawImage = true
                imageBytes += size
                if firstIsDefault && size > 0 { frames[0].parts.append(start ..< end) }
            case Self.fdat:
                guard sawImage, frames.count > (firstIsDefault ? 1 : 0), size >= 4, number(start) == sequence else { return nil }
                if size > 4 { frames[frames.count - 1].parts.append(start + 4 ..< end) }
                sequence += 1
            case 0x69434350:
                guard !sawImage, !sawProfile, palette == 0 else { return nil }
                sawProfile = true
                if size <= 4096 {
                    guard let separator = input[start ..< end].firstIndex(of: 0), (1 ... 79).contains(separator - start),
                          separator + 2 < end, input[separator + 1] == 0 else { return nil }
                    profile = separator + 2 ..< end
                    shared += input[position ..< end + 4]
                }
            case 0x504c5445, 0x74524e53:
                guard !sawImage else { return nil }
                if type == 0x504c5445 {
                    guard color != 0, color != 4, palette == 0, !transparency, (3 ... 768).contains(size), size.isMultiple(of: 3) else { return nil }
                    palette = size / 3
                    guard color != 3 || palette <= 1 << depth else { return nil }
                } else {
                    guard !transparency else { return nil }
                    switch color {
                    case 0: guard size == 2 else { return nil }
                    case 2: guard size == 6 else { return nil }
                    case 3: guard size > 0, size <= palette else { return nil }
                    default: return nil
                    }
                    transparency = true
                }
                shared += input[position ..< end + 4]
            case Self.iend:
                guard size == 0, imageBytes > 0, frames.count == declared, frames.last?.parts.isEmpty == false else { return nil }
                return
            default:
                guard type & 0x20000000 != 0 else { return nil }
            }
            position = end + 4
        }
        return nil
    }

    private func png(_ frame: Frame) -> [UInt8] {
        func encoded(_ n: Int) -> [UInt8] { [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: n >> $0) } }
        var file = Self.signature
        func append(_ type: Int, _ payload: [UInt8]) {
            let name = encoded(type)
            var crc = PlatformCRC32()
            crc.update(name)
            crc.update(payload)
            file += encoded(payload.count)
            file += name
            file += payload
            file += encoded(Int(crc.value))
        }
        append(Self.ihdr, encoded(frame.width) + encoded(frame.height) + Array(bytes[24 ... 28]))
        file += shared
        for part in frame.parts { append(Self.idat, Array(bytes[part])) }
        append(Self.iend, [])
        return file
    }

    func image(at index: Int, maximum: Int, workingSet: ImageDecodeWorkingSet, isCancelled: () -> Bool) throws -> PlatformImage? {
        if let profile {
            let limit = min(4 * 1024 * 1024, 64 * 1024 * 1024 / frames.count)
            try workingSet.reserve(4 * limit + 65536)
            guard !isCancelled(), NativeBoundedInflate.decompress(Data(bytes[profile]), format: .zlib, maximumOutputSize: limit) != nil, !isCancelled() else { return nil }
        }
        let largest = frames.prefix(index + 1).reduce(0) { max($0, $1.width * $1.height) }
        let drawing = width * height * 4 + largest * 20 + bytes.count * 3
        try workingSet.reserve(max(drawing, width * height * 16))
        var canvas = [UInt8](repeating: 0, count: width * height * 4)
        for i in 0 ... index {
            let frame = frames[i]
            guard !isCancelled(), let pixels = PictureDecoder.packed(png(frame), width: frame.width, height: frame.height) else { return nil }
            if i != index && frame.disposal == 2 { continue }
            for y in 0 ..< frame.height {
                if isCancelled() { return nil }
                let row = ((frame.y + y) * width + frame.x) * 4
                for x in 0 ..< frame.width {
                    let src = (y * frame.width + x) * 4, dst = row + x * 4
                    if i != index && frame.disposal == 1 {
                        for c in 0 ..< 4 { canvas[dst + c] = 0 }
                    } else if frame.blend == 0 {
                        for c in 0 ..< 4 { canvas[dst + c] = pixels[src + c] }
                    } else {
                        let inverse = 255 - Int(pixels[src + 3])
                        for c in 0 ..< 4 {
                            canvas[dst + c] = UInt8(clamping: Int(pixels[src + c]) + (inverse * Int(canvas[dst + c]) + 127) / 255)
                        }
                    }
                }
            }
        }
        guard !isCancelled() else { return nil }
        return PictureDecoder.picture(Data(canvas), width: width, height: height, maximumSide: maximum)
    }
}
