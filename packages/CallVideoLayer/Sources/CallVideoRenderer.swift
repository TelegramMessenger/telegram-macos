import Foundation
import PlatformServices

extension CallVideoFrame {
    public enum Pixels {
        case bgra([UInt8], stride: Int)
        case nv12(y: [UInt8], strideY: Int, uv: [UInt8], strideUV: Int)
    }

    public func render(_ pixels: Pixels) -> PlatformImage? {
        switch (pixelLayout, pixels) {
        case let (.bgra(size), .bgra(bytes, stride)):
            guard size.covers(bytes, stride, 4) else { return nil }
            return image(size) { x, y in
                let i = y * stride + x * 4
                return (bytes[i + 2], bytes[i + 1], bytes[i])
            }
        case let (.biPlanar(size, chroma), .nv12(y, strideY, uv, strideUV)):
            guard chroma.width == size.width - size.width / 2, chroma.height == size.height - size.height / 2,
                  size.covers(y, strideY, 1), chroma.covers(uv, strideUV, 2) else { return nil }
            return image(size) { column, row in
                let i = (row / 2) * strideUV + (column / 2) * 2
                let luma = Float(y[row * strideY + column])
                let u = Float(uv[i]) - 127.5, v = Float(uv[i + 1]) - 127.5
                func byte(_ value: Float) -> UInt8 { UInt8(clamping: Int(value.rounded())) }
                return (byte(luma + 1.403 * v), byte(luma - 0.344 * u - 0.714 * v), byte(luma + 1.770 * u))
            }
        default:
            return nil
        }
    }

    private func image(_ size: Plane, rgb: (Int, Int) -> (UInt8, UInt8, UInt8)) -> PlatformImage? {
        let w = size.width, h = size.height
        guard w <= 16_777_216 / h else { return nil }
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

private extension CallVideoFrame.Plane {
    func covers(_ bytes: [UInt8], _ stride: Int, _ channels: Int) -> Bool {
        guard width <= Int(Int32.max) / channels else { return false }
        return Self(width: width * channels, height: height).covers(count: bytes.count, stride: stride)
    }
}
