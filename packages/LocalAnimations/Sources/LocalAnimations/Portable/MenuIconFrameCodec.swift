import Foundation

public enum MenuIconFrameCodec {
    public struct Layout: Equatable, Sendable {
        public let width: Int, height: Int, bytesPerRow: Int, alphaOffset: Int
        public init(width: Int, height: Int, bytesPerRow: Int, alphaOffset: Int) {
            (self.width, self.height, self.bytesPerRow, self.alphaOffset) = (width, height, bytesPerRow, alphaOffset)
        }
    }

    public enum Pixels: Equatable, Sendable { case mask([UInt8]), bytes([UInt8]) }

    public static func alphaOffset(rawValue: UInt32, alphaMask: UInt32, byteOrderMask: UInt32, byteOrder32Little: UInt32, premultipliedFirst: UInt32, first: UInt32, premultipliedLast: UInt32, last: UInt32) -> Int? {
        let alpha = rawValue & alphaMask, little = rawValue & byteOrderMask == byteOrder32Little
        if alpha == premultipliedFirst || alpha == first { return little ? 3 : 0 }
        if alpha == premultipliedLast || alpha == last { return little ? 0 : 3 }
        return nil
    }

    public static func expand(_ channels: [UInt8], plane: [UInt8], layout: Layout) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: layout.height * layout.bytesPerRow)
        for y in 0 ..< layout.height {
            for x in 0 ..< layout.width {
                let alpha = UInt32(plane[y * layout.width + x])
                guard alpha > 0 else { continue }
                let base = y * layout.bytesPerRow + x * 4
                for c in 0 ..< 4 { bytes[base + c] = c == layout.alphaOffset ? UInt8(alpha) : UInt8((UInt32(channels[c]) * alpha + 127) / 255) }
            }
        }
        return bytes
    }

    public static func classify(data: Data, layout: Layout) -> (plane: [UInt8], pixels: Pixels)? {
        guard layout.width > 0, layout.height > 0, layout.bytesPerRow >= layout.width * 4, data.count >= layout.height * layout.bytesPerRow else { return nil }
        var bytes = [UInt8](repeating: 0, count: layout.height * layout.bytesPerRow), plane = [UInt8](repeating: 0, count: layout.width * layout.height), full: [UInt8]?
        for y in 0 ..< layout.height {
            for x in 0 ..< layout.width {
                let base = y * layout.bytesPerRow + x * 4
                for c in 0 ..< 4 { bytes[base + c] = data[data.startIndex + base + c] }
                let alpha = bytes[base + layout.alphaOffset]
                plane[y * layout.width + x] = alpha
                if alpha == 255, full == nil { full = Array(bytes[base ..< base + 4]) }
            }
        }
        if let full, expand(full, plane: plane, layout: layout) == bytes { return (plane, .mask(full)) }
        return (plane, .bytes(bytes))
    }
}
