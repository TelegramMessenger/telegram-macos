import Foundation
import PlatformServices

extension CallVideoFrame {
    public struct Pixels {
        let y: [UInt8], strideY: Int
        let u: [UInt8], strideU: Int
        let v: [UInt8], strideV: Int

        public init(y: [UInt8], strideY: Int, u: [UInt8], strideU: Int, v: [UInt8], strideV: Int) {
            (self.y, self.strideY, self.u, self.strideU, self.v, self.strideV) = (y, strideY, u, strideU, v, strideV)
        }
    }

    public var fitsSoftwareRenderer: Bool {
        switch pixelLayout {
        case let .bgra(size), let .biPlanar(size, _):
            return size.width <= 16_777_216 / size.height
        }
    }

    public func render(_ pixels: Pixels) -> PlatformImage? {
        bitmap(pixels, order: .rgba).flatMap { PlatformImage(width: $0.width, height: $0.height, pixels: PlatformPixels(premultipliedRGBA: Data($0.bytes))) }
    }
}
