import Foundation
import PlatformServices

public struct CallVideoViewport: Equatable {
    public enum Gravity { case aspectFit, aspectFill }
    public let width: Int
    public let height: Int
    public let gravity: Gravity

    public init?(width: Int, height: Int, gravity: Gravity) {
        guard width > 0, height > 0, width <= 16_777_216 / height else { return nil }
        self.width = width
        self.height = height
        self.gravity = gravity
    }

    func render(_ image: PlatformImage) -> PlatformImage? {
        if image.width == width && image.height == height { return image }
        guard let pixels = image.pixels else { return nil }
        let sx = Double(width) / Double(image.width), sy = Double(height) / Double(image.height)
        let scale = gravity == .aspectFit ? min(sx, sy) : max(sx, sy)
        func indices(_ source: Int, _ target: Int) -> [Int] {
            let extent = max(1, Int((Double(source) * scale).rounded()))
            let origin = (target - extent) / 2
            return (0 ..< target).map { index in
                let offset = index - origin
                guard offset >= 0, offset < extent else { return -1 }
                return min(source - 1, Int((Double(offset) + 0.5) * Double(source) / Double(extent)))
            }
        }
        let columns = indices(image.width, width)
        let rows = indices(image.height, height)
        let input = [UInt8](pixels.premultipliedRGBA)
        var output = [UInt8](repeating: 0, count: width * height * 4)
        for (y, row) in rows.enumerated() {
            for (x, column) in columns.enumerated() {
                let dst = (y * width + x) * 4
                output[dst + 3] = 255
                guard row >= 0, column >= 0 else { continue }
                let src = (row * image.width + column) * 4
                output[dst] = input[src]
                output[dst + 1] = input[src + 1]
                output[dst + 2] = input[src + 2]
            }
        }
        return PlatformImage(width: width, height: height, pixels: PlatformPixels(premultipliedRGBA: Data(output)))
    }
}

extension CallVideoFrame {
    public enum Pixels {
        case bgra([UInt8], stride: Int)
        case nv12(y: [UInt8], strideY: Int, uv: [UInt8], strideUV: Int)
        case i420(y: [UInt8], strideY: Int, u: [UInt8], strideU: Int, v: [UInt8], strideV: Int)
    }

    var fitsSoftwareRenderer: Bool {
        switch pixelLayout {
        case let .bgra(size), let .biPlanar(size, _):
            return size.width <= 16_777_216 / size.height
        }
    }

    public func render(_ pixels: Pixels) -> PlatformImage? {
        guard fitsSoftwareRenderer else { return nil }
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
            return yuv(size, y, strideY) { column, row in
                let i = row * strideUV + column * 2
                return (uv[i], uv[i + 1])
            }
        case let (.biPlanar(size, chroma), .i420(y, strideY, u, strideU, v, strideV)):
            guard let layout = I420Layout(width: size.width, height: size.height), layout.chroma == chroma,
                  layout.acceptsI420(y: (y.count, strideY), u: (u.count, strideU), v: (v.count, strideV)) else { return nil }
            return yuv(size, y, strideY) { column, row in
                (u[row * strideU + column], v[row * strideV + column])
            }
        default:
            return nil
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

private extension CallVideoFrame.Plane {
    func covers(_ bytes: [UInt8], _ stride: Int, _ channels: Int) -> Bool {
        guard width <= Int(Int32.max) / channels else { return false }
        return Self(width: width * channels, height: height).covers(count: bytes.count, stride: stride)
    }
}
