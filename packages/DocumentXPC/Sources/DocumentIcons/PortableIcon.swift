import DocumentRecords
import Foundation
import LoomWireBytes

public struct PortableIcon {
    private static let png: [UInt8] = [137, 80, 78, 71, 13, 10, 26, 10]
    private static let maximumEntries = 4096
    public static let icoSignature: [UInt8] = [0, 0, 1, 0]
    private let data: Data

    public init?(_ data: Data) {
        guard data.starts(with: Self.png) || data.starts(with: Self.icoSignature) else { return nil }
        self.data = data
    }

    public var count: Int {
        data.starts(with: Self.icoSignature) ? validFrames().count : 1
    }

    public func preview(fitting size: CGSize?, pixelLimit: Int, frameIndex: Int? = nil) -> DocumentImagePreview? {
        guard data.starts(with: Self.icoSignature) else {
            if let frameIndex, frameIndex != 0 { return nil }
            return IconPNG(Array(data), pixelLimit: pixelLimit)?.preview(size)
        }
        var frames = validFrames()
        let entry: Frame?
        if let frameIndex {
            frames.sort { $0.rank(for: nil) < $1.rank(for: nil) }
            entry = frames.indices.contains(frameIndex) ? frames[frameIndex] : nil
        } else {
            entry = frames.min { $0.rank(for: size) < $1.rank(for: size) }
        }
        guard let entry, entry.width * entry.height <= pixelLimit else { return nil }
        let bytes = data[entry.range]
        if bytes.starts(with: Self.png) {
            return IconPNG(Array(bytes), pixelLimit: pixelLimit, frame: entry.size)?.preview(size)
        }
        return bitmap(bytes, frame: entry, fitting: size)
    }

    private enum Alpha { case automatic, explicit, mask }

    private struct Frame {
        let width, height, depth: Int
        let range: Range<Int>
        let header: Int, alpha: Alpha
        var size: CGSize { CGSize(width: CGFloat(width), height: CGFloat(height)) }

        func rank(for target: CGSize?) -> (Int, Int, Int) {
            let fits = target.map { size.width >= $0.width && size.height >= $0.height } ?? false
            return (fits ? 0 : 1, fits ? width * height : -width * height, -depth)
        }
    }

    private func validFrames() -> [Frame] {
        guard data.count >= 6 else { return [] }
        let start = data.startIndex
        let rawCount = Int(LoomWireBytes.word(data, at: start + 4, as: UInt16.self))
        guard rawCount > 0, rawCount <= Self.maximumEntries, 6 + rawCount * 16 <= data.count else { return [] }
        let directory = 6 + rawCount * 16
        var frames: [Frame] = []
        for offset in stride(from: start + 6, to: start + directory, by: 16) {
            let length = Int(LoomWireBytes.word(data, at: offset + 8, as: UInt32.self))
            let position = Int(LoomWireBytes.word(data, at: offset + 12, as: UInt32.self))
            guard position >= directory, length >= 40, position <= data.count - length else { continue }
            let index = start + position
            let depth = Int(LoomWireBytes.word(data, at: offset + 6, as: UInt16.self))
            let width = data[offset] == 0 ? 256 : Int(data[offset])
            let height = data[offset + 1] == 0 ? 256 : Int(data[offset + 1])
            let range = index ..< index + length
            let header = Int(LoomWireBytes.word(data, at: index, as: UInt32.self))
            let alpha: Alpha
            if data[index ..< index + 8].elementsEqual(Self.png) {
                alpha = .automatic
            } else if header == 40 {
                guard classicBitmap(data[range], width: width, height: height) else { continue }
                alpha = .automatic
            } else {
                guard let mode = extendedBitmap(data[range], header: header, width: width, height: height) else { continue }
                alpha = mode
            }
            frames.append(Frame(width: width, height: height, depth: depth, range: range, header: header, alpha: alpha))
        }
        return frames
    }

    private func classicBitmap(_ bytes: Data, width: Int, height: Int) -> Bool {
        guard bytes.count >= 40 else { return false }
        let start = bytes.startIndex
        func word(_ offset: Int) -> Int { Int(LoomWireBytes.word(bytes, at: start + offset, as: UInt32.self)) }
        guard word(4) == width, word(8) == height * 2, word(16) == 0,
              LoomWireBytes.word(bytes, at: start + 12, as: UInt16.self) == 1 else { return false }
        let depth = Int(LoomWireBytes.word(bytes, at: start + 14, as: UInt16.self))
        guard [1, 4, 8, 24, 32].contains(depth) else { return false }
        let maximumColors = depth <= 8 ? 1 << depth : 0
        let colors = word(32) == 0 ? maximumColors : word(32)
        guard colors <= maximumColors else { return false }
        let row = (width * depth + 31) / 32 * 4
        return start + 40 + colors * 4 + row * height <= bytes.endIndex
    }

    private func extendedBitmap(_ bytes: Data, header: Int, width: Int, height: Int) -> Alpha? {
        guard (header == 108 || header == 124), bytes.count >= header else { return nil }
        func word(_ offset: Int) -> UInt32 { LoomWireBytes.word(bytes, at: bytes.startIndex + offset, as: UInt32.self) }
        guard word(4) == width, word(8) == height * 2, word(12) == 0x00200001, word(32) == 0,
              word(56) == 0x73524742 || bytes[bytes.startIndex + 56 ..< bytes.startIndex + 108].allSatisfy({ $0 == 0 }),
              header == 108 || (word(112) == 0 && word(116) == 0 && word(120) == 0) else { return nil }
        let alpha: Alpha
        switch word(16) {
        case 0:
            alpha = word(52) == 0xff000000 ? .explicit : .automatic
        case 3:
            guard word(40) == 0x00ff0000, word(44) == 0x0000ff00, word(48) == 0x000000ff,
                  word(52) == 0 || word(52) == 0xff000000 else { return nil }
            alpha = word(52) == 0 ? .mask : .explicit
        default: return nil
        }
        let remaining = bytes.count - header - width * height * 4
        guard remaining >= (width + 31) / 32 * 4 * height || (remaining == 0 && alpha == .explicit) else { return nil }
        return alpha
    }

    private func bitmap(_ bytes: Data, frame: Frame, fitting size: CGSize?) -> DocumentImagePreview? {
        let width = frame.width, height = frame.height
        let start = bytes.startIndex
        func word(_ offset: Int) -> Int { Int(LoomWireBytes.word(bytes, at: start + offset, as: UInt32.self)) }
        guard word(4) == width, word(8) == height * 2, frame.header != 40 || word(16) == 0,
              LoomWireBytes.word(bytes, at: start + 12, as: UInt16.self) == 1 else { return nil }
        let depth = Int(LoomWireBytes.word(bytes, at: start + 14, as: UInt16.self))
        guard [1, 4, 8, 24, 32].contains(depth) else { return nil }
        let maximumColors = depth <= 8 ? 1 << depth : 0
        let colors = word(32) == 0 ? maximumColors : word(32)
        guard colors <= maximumColors else { return nil }
        let row = (width * depth + 31) / 32 * 4, maskRow = (width + 31) / 32 * 4
        let palette = start + frame.header, pixels = palette + colors * 4, mask = pixels + row * height
        guard mask <= bytes.endIndex else { return nil }
        let alpha = frame.alpha == .explicit || (frame.alpha == .automatic && depth == 32 && stride(from: pixels + 3, to: mask, by: 4).contains { bytes[$0] != 0 })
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
        DocumentImagePreview(data: Data(bytes), width: width, height: height, size: size ?? CGSize(width: CGFloat(width), height: CGFloat(height)))
    }
}
