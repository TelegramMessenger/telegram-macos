import DocumentRecords
import Foundation
import LoomWireBytes

struct PortableIcon {
    private static let png: [UInt8] = [137, 80, 78, 71, 13, 10, 26, 10]
    private static let ico: [UInt8] = [0, 0, 1, 0]
    private let data: Data

    init?(_ data: Data) {
        guard data.starts(with: Self.png) || data.starts(with: Self.ico) else { return nil }
        self.data = data
    }

    func preview(fitting size: CGSize?, pixelLimit: Int) -> DocumentImagePreview? {
        guard data.starts(with: Self.ico) else { return IconPNG(Array(data), pixelLimit: pixelLimit)?.preview(size) }
        guard let entry = frame(fitting: size), entry.width * entry.height <= pixelLimit else { return nil }
        let bytes = data[entry.range]
        if bytes.starts(with: Self.png) {
            return IconPNG(Array(bytes), pixelLimit: pixelLimit, frame: entry.size)?.preview(size)
        }
        return bitmap(bytes, width: entry.width, height: entry.height, fitting: size)
    }

    private struct Frame {
        let width, height, depth: Int
        let range: Range<Int>
        var size: CGSize { CGSize(width: width, height: height) }

        func rank(for target: CGSize?) -> (Int, Int, Int) {
            let fits = target.map { size.width >= $0.width && size.height >= $0.height } ?? false
            return (fits ? 0 : 1, fits ? width * height : -width * height, -depth)
        }
    }

    private func frame(fitting size: CGSize?) -> Frame? {
        let start = data.startIndex
        guard data.count >= 6 else { return nil }
        let count = Int(LoomWireBytes.word(data, at: start + 4, as: UInt16.self))
        let directory = 6 + count * 16
        guard directory <= data.count else { return nil }
        var best: Frame?
        for offset in stride(from: start + 6, to: start + directory, by: 16) {
            let length = Int(LoomWireBytes.word(data, at: offset + 8, as: UInt32.self))
            let position = Int(LoomWireBytes.word(data, at: offset + 12, as: UInt32.self))
            guard position >= directory, length >= 40, position <= data.count - length else { continue }
            let index = start + position
            guard data[index ..< index + 8].elementsEqual(Self.png) || LoomWireBytes.word(data, at: index, as: UInt32.self) == 40 else { continue }
            let depth = Int(LoomWireBytes.word(data, at: offset + 6, as: UInt16.self))
            let width = Int(data[offset]), height = Int(data[offset + 1])
            let frame = Frame(width: width == 0 ? 256 : width, height: height == 0 ? 256 : height, depth: depth, range: index ..< index + length)
            if best.map({ frame.rank(for: size) < $0.rank(for: size) }) ?? true { best = frame }
        }
        return best
    }

    private func bitmap(_ bytes: Data, width: Int, height: Int, fitting size: CGSize?) -> DocumentImagePreview? {
        let start = bytes.startIndex
        func word(_ offset: Int) -> Int { Int(LoomWireBytes.word(bytes, at: start + offset, as: UInt32.self)) }
        guard bytes.count >= 40, word(0) == 40, word(4) == width, word(8) == height * 2, word(16) == 0,
              LoomWireBytes.word(bytes, at: start + 12, as: UInt16.self) == 1 else { return nil }
        let depth = Int(LoomWireBytes.word(bytes, at: start + 14, as: UInt16.self))
        guard [1, 4, 8, 24, 32].contains(depth) else { return nil }
        let maximumColors = depth <= 8 ? 1 << depth : 0
        let colors = word(32) == 0 ? maximumColors : word(32)
        guard colors <= maximumColors else { return nil }
        let row = (width * depth + 31) / 32 * 4, maskRow = (width + 31) / 32 * 4
        let palette = start + 40, pixels = palette + colors * 4, mask = pixels + row * height
        guard mask <= bytes.endIndex else { return nil }
        let alpha = depth == 32 && stride(from: pixels + 3, to: mask, by: 4).contains { bytes[$0] != 0 }
        guard mask + maskRow * height <= bytes.endIndex || (alpha && mask == bytes.endIndex) else { return nil }
        var result = IconPixels(width: width, height: height)
        for y in 0 ..< height {
            for x in 0 ..< width {
                var position = pixels + y * row + x * depth / 8
                if colors > 0 {
                    let entry = IconPixels.sample(bytes[position], x: x, depth: depth)
                    guard entry < colors else { return nil }
                    position = palette + entry * 4
                }
                let opacity = alpha ? bytes[position + 3] : (IconPixels.sample(bytes[mask + y * maskRow + x / 8], x: x, depth: 1) == 0 ? 255 : 0)
                result.set(bytes[position + 2], bytes[position + 1], bytes[position], opacity, at: (height - 1 - y) * width + x)
            }
        }
        return result.preview(size)
    }
}

struct IconPixels {
    let width, height: Int
    private var bytes: [UInt8]

    init(width: Int, height: Int) {
        self.width = width
        self.height = height
        bytes = [UInt8](repeating: 0, count: width * height * 4)
    }

    static func sample(_ byte: UInt8, x: Int, depth: Int) -> Int {
        Int(byte) >> (8 - depth - x * depth % 8) & ((1 << depth) - 1)
    }

    mutating func set(_ red: UInt8, _ green: UInt8, _ blue: UInt8, _ alpha: UInt8, at pixel: Int) {
        func channel(_ value: UInt8) -> UInt8 { UInt8((Int(value) * Int(alpha) + 127) / 255) }
        let index = pixel * 4
        bytes[index] = channel(red)
        bytes[index + 1] = channel(green)
        bytes[index + 2] = channel(blue)
        bytes[index + 3] = alpha
    }

    func preview(_ size: CGSize?) -> DocumentImagePreview {
        DocumentImagePreview(data: Data(bytes), width: width, height: height, size: size ?? CGSize(width: width, height: height))
    }
}
