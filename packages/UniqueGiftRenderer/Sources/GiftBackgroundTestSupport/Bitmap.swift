import Foundation
import UniqueGiftRenderer

public struct Bitmap {
    public let width: Int
    public let height: Int
    public let bytes: [UInt8]

    public init(_ pixels: UniqueGiftPixels) {
        (width, height) = (pixels.width, pixels.height)
        bytes = (0 ..< pixels.width * pixels.height).flatMap { index -> [UInt8] in
            let offset = index / pixels.width * pixels.bytesPerRow + index % pixels.width * 4
            return [pixels.bgra[offset + 2], pixels.bgra[offset + 1], pixels.bgra[offset], pixels.bgra[offset + 3]]
        }
    }

    public init(width: Int, height: Int, bytes: [UInt8]) {
        (self.width, self.height, self.bytes) = (width, height, bytes)
    }

    public func pixel(_ x: Int, _ y: Int) -> (r: Int, g: Int, b: Int, a: Int) {
        let offset = (y * self.width + x) * 4
        return (Int(self.bytes[offset]), Int(self.bytes[offset + 1]), Int(self.bytes[offset + 2]), Int(self.bytes[offset + 3]))
    }
}

public func channels(_ rgb: UInt32) -> (Int, Int, Int) {
    return (Int((rgb >> 16) & 0xff), Int((rgb >> 8) & 0xff), Int(rgb & 0xff))
}
