import DocumentRecords
import Foundation
import LoomWireBytes

public struct IconPNG {
    public let width, height: Int
    private let depth, channels: Int
    private let color: UInt8
    private let interlaced: Bool
    private var palette: [UInt8] = []
    private var transparency: [UInt8] = []
    private var compressed: [UInt8] = []

    public init?(_ bytes: [UInt8], pixelLimit: Int, frame: CGSize? = nil) {
        func word(_ index: Int) -> Int {
            bytes[index ..< index + 4].reduce(0) { $0 << 8 | Int($1) }
        }
        guard bytes.count >= 33, word(8) == 13, bytes[12 ..< 16].elementsEqual("IHDR".utf8),
              Int(LoomInflater.crc32(bytes, 12 ..< 29)) == word(29) else { return nil }
        width = word(16)
        height = word(20)
        depth = Int(bytes[24])
        color = bytes[25]
        interlaced = bytes[28] == 1
        guard DocumentLimits.validDimensions(width: width, height: height), width * height <= pixelLimit,
              bytes[26] == 0, bytes[27] == 0, bytes[28] <= 1 else { return nil }
        if let frame, frame.width != CGFloat(width) || frame.height != CGFloat(height) { return nil }
        switch color {
        case 0, 3: channels = 1
        case 2: channels = 3
        case 4: channels = 2
        case 6: channels = 4
        default: return nil
        }
        guard depth == 8 || (depth == 16 && color != 3) || (channels == 1 && [1, 2, 4].contains(depth)) else { return nil }

        var index = 33, started = false, ended = false
        while index <= bytes.count - 12 {
            let length = word(index), start = index + 8, end = start + length
            guard end <= bytes.count - 4, Int(LoomInflater.crc32(bytes, index + 4 ..< end)) == word(end) else { return nil }
            let chunk = bytes[start ..< end]
            switch String(decoding: bytes[index + 4 ..< start], as: UTF8.self) {
            case "PLTE":
                guard !started, palette.isEmpty, transparency.isEmpty, color != 0, color != 4,
                      length > 0, length % 3 == 0, length / 3 <= min(256, 1 << depth) else { return nil }
                palette = Array(chunk)
            case "tRNS":
                guard !started, transparency.isEmpty else { return nil }
                switch color {
                case 0, 2:
                    guard length == channels * 2 else { return nil }
                    for i in stride(from: start, to: end, by: 2) {
                        guard Int(bytes[i]) * 256 + Int(bytes[i + 1]) < 1 << depth else { return nil }
                    }
                case 3: guard length > 0, length <= palette.count / 3 else { return nil }
                default: return nil
                }
                transparency = Array(chunk)
            case "IDAT":
                guard !ended, color != 3 || !palette.isEmpty else { return nil }
                started = true
                compressed.append(contentsOf: chunk)
            case "IEND":
                guard !compressed.isEmpty, length == 0 else { return nil }
                return
            default:
                guard bytes[index + 4] & 32 != 0 else { return nil }
                if started { ended = true }
            }
            index = end + 4
        }
        return nil
    }

    private struct Pass {
        let x, y, dx, dy, columns, rows, rowBytes: Int
    }

    private static let adam7 = [
        (0, 0, 8, 8), (4, 0, 8, 8), (0, 4, 4, 8), (2, 0, 4, 4),
        (0, 2, 2, 4), (1, 0, 2, 2), (0, 1, 1, 2)
    ]

    public func preview(_ size: CGSize?) -> DocumentImagePreview? {
        let bits = channels * depth
        let layout = interlaced ? Self.adam7 : [(0, 0, 1, 1)]
        let passes = layout.compactMap { x, y, dx, dy -> Pass? in
            guard x < width, y < height else { return nil }
            let columns = (width - x + dx - 1) / dx, rows = (height - y + dy - 1) / dy
            return Pass(x: x, y: y, dx: dx, dy: dy, columns: columns, rows: rows, rowBytes: 1 + (columns * bits + 7) / 8)
        }
        let expected = passes.reduce(0) { $0 + $1.rowBytes * $1.rows }
        guard var raw = LoomInflater.zlib(compressed, expected: expected) else { return nil }
        var pixels = IconPixels(width: width, height: height)
        var line = 0
        for pass in passes {
            for y in 0 ..< pass.rows {
                guard unfilter(&raw, line: line, row: pass.rowBytes, first: y == 0, distance: (bits + 7) / 8) else { return nil }
                let start = (pass.y + y * pass.dy) * width + pass.x
                for x in 0 ..< pass.columns {
                    let position = line + 1 + x * bits / 8
                    guard writePixel(raw, position: position, x: x, into: &pixels, at: start + x * pass.dx) else { return nil }
                }
                line += pass.rowBytes
            }
        }
        return pixels.preview(size)
    }

    private func writePixel(_ raw: [UInt8], position: Int, x: Int, into pixels: inout IconPixels, at index: Int) -> Bool {
        func sample(_ channel: Int) -> Int {
            if depth == 8 { return Int(raw[position + channel]) }
            if depth < 8 { return IconPixels.sample(raw[position], x: x, depth: depth) }
            let offset = position + channel * 2
            return Int(raw[offset]) * 256 + Int(raw[offset + 1])
        }
        func byte(_ value: Int) -> UInt8 {
            if depth == 8 { return UInt8(value) }
            let maximum = (1 << depth) - 1
            return UInt8((value * 255 + maximum / 2) / maximum)
        }
        func key(_ channel: Int) -> Int {
            Int(transparency[channel * 2]) * 256 + Int(transparency[channel * 2 + 1])
        }
        let first = sample(0)
        switch color {
        case 3:
            let entry = first * 3
            guard entry < palette.count else { return false }
            let alpha = first < transparency.count ? transparency[first] : 255
            pixels.set(palette[entry], palette[entry + 1], palette[entry + 2], alpha, at: index)
        case 0, 4:
            let gray = byte(first)
            let clear = !transparency.isEmpty && key(0) == first
            let alpha = color == 4 ? byte(sample(1)) : clear ? 0 : 255
            pixels.set(gray, gray, gray, alpha, at: index)
        default:
            let green = sample(1), blue = sample(2)
            let clear = !transparency.isEmpty && key(0) == first && key(1) == green && key(2) == blue
            let alpha = color == 6 ? byte(sample(3)) : clear ? 0 : 255
            pixels.set(byte(first), byte(green), byte(blue), alpha, at: index)
        }
        return true
    }

    private func unfilter(_ bytes: inout [UInt8], line: Int, row: Int, first: Bool, distance: Int) -> Bool {
        let filter = bytes[line]
        if filter == 0 { return true }
        for index in line + 1 ..< line + row {
            let left = index > line + distance ? Int(bytes[index - distance]) : 0
            let up = first ? 0 : Int(bytes[index - row])
            let predictor: Int
            switch filter {
            case 1: predictor = left
            case 2: predictor = up
            case 3: predictor = (left + up) / 2
            case 4:
                let corner = !first && index > line + distance ? Int(bytes[index - row - distance]) : 0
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
