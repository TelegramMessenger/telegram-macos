import DocumentRecords
import Foundation
import LoomWireBytes

struct IconPNG {
    let width, height: Int
    private let depth, channels: Int
    private let color: UInt8
    private var palette: [UInt8] = []
    private var transparency: [UInt8] = []
    private var compressed: [UInt8] = []

    init?(_ bytes: [UInt8], pixelLimit: Int, frame: CGSize? = nil) {
        func word(_ index: Int) -> Int {
            bytes[index ..< index + 4].reduce(0) { $0 << 8 | Int($1) }
        }
        guard bytes.count >= 33, word(8) == 13, bytes[12 ..< 16].elementsEqual("IHDR".utf8),
              Int(LoomInflater.crc32(bytes, 12 ..< 29)) == word(29) else { return nil }
        width = word(16)
        height = word(20)
        depth = Int(bytes[24])
        color = bytes[25]
        guard DocumentLimits.validDimensions(width: width, height: height), width * height <= pixelLimit,
              frame == nil || frame == CGSize(width: width, height: height),
              bytes[26] == 0, bytes[27] == 0, bytes[28] == 0 else { return nil }
        switch color {
        case 0, 3: channels = 1
        case 2: channels = 3
        case 4: channels = 2
        case 6: channels = 4
        default: return nil
        }
        guard depth == 8 || (channels == 1 && [1, 2, 4].contains(depth)) else { return nil }

        var index = 33, started = false, ended = false
        while index <= bytes.count - 12 {
            let length = word(index), start = index + 8, end = start + length
            guard end <= bytes.count - 4, Int(LoomInflater.crc32(bytes, index + 4 ..< end)) == word(end) else { return nil }
            let chunk = bytes[start ..< end]
            switch String(decoding: bytes[index + 4 ..< start], as: UTF8.self) {
            case "PLTE":
                guard !started, palette.isEmpty, transparency.isEmpty, color != 0, color != 4,
                      length > 0, length % 3 == 0, length / 3 <= 1 << depth else { return nil }
                palette = Array(chunk)
            case "tRNS":
                guard !started, transparency.isEmpty else { return nil }
                switch color {
                case 0: guard length == 2, bytes[start] == 0, Int(bytes[start + 1]) < 1 << depth else { return nil }
                case 2: guard length == 6, bytes[start] == 0, bytes[start + 2] == 0, bytes[start + 4] == 0 else { return nil }
                case 3: guard length > 0, length <= palette.count / 3 else { return nil }
                default: return nil
                }
                transparency = Array(chunk)
            case "IDAT":
                guard !ended, color != 3 || !palette.isEmpty else { return nil }
                started = true
                compressed.append(contentsOf: chunk)
            case "IEND":
                guard !compressed.isEmpty, length == 0, end + 4 == bytes.count else { return nil }
                return
            default:
                guard bytes[index + 4] & 32 != 0 else { return nil }
                if started { ended = true }
            }
            index = end + 4
        }
        return nil
    }

    func preview(_ size: CGSize?) -> DocumentImagePreview? {
        let row = (width * channels * depth + 7) / 8 + 1
        guard var raw = LoomInflater.zlib(compressed, expected: row * height) else { return nil }
        var pixels = IconPixels(width: width, height: height)
        for y in 0 ..< height {
            let line = y * row
            guard unfilter(&raw, line: line, row: row) else { return nil }
            for x in 0 ..< width {
                let position = line + 1 + x * channels * depth / 8
                let first = raw[position]
                switch color {
                case 0, 3:
                    let sample = IconPixels.sample(first, x: x, depth: depth)
                    if color == 0 {
                        let gray = UInt8(sample * 255 / ((1 << depth) - 1))
                        pixels.append(gray, gray, gray, transparency.last == UInt8(sample) ? 0 : 255)
                    } else {
                        let entry = sample * 3
                        guard entry < palette.count else { return nil }
                        pixels.append(palette[entry], palette[entry + 1], palette[entry + 2], sample < transparency.count ? transparency[sample] : 255)
                    }
                case 4:
                    pixels.append(first, first, first, raw[position + 1])
                default:
                    let green = raw[position + 1], blue = raw[position + 2]
                    let clear = !transparency.isEmpty && transparency[1] == first && transparency[3] == green && transparency[5] == blue
                    pixels.append(first, green, blue, color == 6 ? raw[position + 3] : clear ? 0 : 255)
                }
            }
        }
        return pixels.preview(size)
    }

    private func unfilter(_ bytes: inout [UInt8], line: Int, row: Int) -> Bool {
        let filter = bytes[line]
        if filter == 0 { return true }
        for index in line + 1 ..< line + row {
            let left = index > line + channels ? Int(bytes[index - channels]) : 0
            let up = line > 0 ? Int(bytes[index - row]) : 0
            let predictor: Int
            switch filter {
            case 1: predictor = left
            case 2: predictor = up
            case 3: predictor = (left + up) / 2
            case 4:
                let corner = line > 0 && index > line + channels ? Int(bytes[index - row - channels]) : 0
                let estimate = left + up - corner
                let a = abs(estimate - left), b = abs(estimate - up), c = abs(estimate - corner)
                predictor = a <= b && a <= c ? left : b <= c ? up : corner
            default: return false
            }
            bytes[index] &+= UInt8(predictor)
        }
        return true
    }
}
