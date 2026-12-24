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
        guard fitsSoftwareRenderer, case let .biPlanar(size, chroma) = pixelLayout, let layout = I420Layout(width: size.width, height: size.height), layout.chroma == chroma,
              layout.acceptsI420(y: (pixels.y.count, pixels.strideY), u: (pixels.u.count, pixels.strideU), v: (pixels.v.count, pixels.strideV)) else { return nil }
        return yuv(size, pixels.y, pixels.strideY) { column, row in
            (pixels.u[row * pixels.strideU + column], pixels.v[row * pixels.strideV + column])
        }
    }

    private func yuv(_ size: Plane, _ y: [UInt8], _ stride: Int, chroma: (Int, Int) -> (UInt8, UInt8)) -> PlatformImage? {
        image(size) { column, row in
            let luma = Float(y[row * stride + column])
            let sample = chroma(column / 2, row / 2)
            let u = Float(sample.0) - 127.5, v = Float(sample.1) - 127.5
            func byte(_ value: Float) -> UInt8 { UInt8(clamping: Int(value.rounded())) }
            return (byte(luma + 1.403 * v), byte(luma - 0.344 * u - 0.714 * v), byte(luma + 1.770 * u))
        }
    }

    private func image(_ size: Plane, rgb: (Int, Int) -> (UInt8, UInt8, UInt8)) -> PlatformImage? {
        let w = size.width, h = size.height
        let width, height: Int
        var dx, dy: Int
        switch rotationAngle {
        case 0: (width, height, dx, dy) = (w, h, 1, w)
        case Float.pi / 2: (width, height, dx, dy) = (h, w, h, -1)
        case Float.pi: (width, height, dx, dy) = (w, h, -1, -w)
        case Float.pi * 3 / 2: (width, height, dx, dy) = (h, w, -h, 1)
        default: return nil
        }
        if mirrorDirection.contains(.horizontal) { dx = -dx }
        if mirrorDirection.contains(.vertical) { dy = -dy }
        let start = (dx < 0 ? (1 - w) * dx : 0) + (dy < 0 ? (1 - h) * dy : 0)
        var rgba = [UInt8](repeating: 255, count: w * h * 4)
        for y in 0 ..< h {
            var offset = (start + y * dy) * 4
            for x in 0 ..< w {
                let (r, g, b) = rgb(x, y)
                rgba[offset] = r
                rgba[offset + 1] = g
                rgba[offset + 2] = b
                offset += dx * 4
            }
        }
        return PlatformImage(width: width, height: height, pixels: PlatformPixels(premultipliedRGBA: Data(rgba)))
    }
}
