import Foundation

struct MediaOrientation {
    let transform: AffineTransform
    let size: CGSize

    init(_ track: MediaTimeline) { self.init(track.transform, track.size) }

    init(_ t: AffineTransform, _ edges: CGSize) {
        let x = [0, t.m11 * edges.width], y = [0, t.m21 * edges.height]
        let u = [0, t.m12 * edges.width], v = [0, t.m22 * edges.height]
        let across = (min: min(x[0], x[1]) + min(y[0], y[1]), max: max(x[0], x[1]) + max(y[0], y[1]))
        let down = (min: min(u[0], u[1]) + min(v[0], v[1]), max: max(u[0], u[1]) + max(v[0], v[1]))
        size = CGSize(width: across.max - across.min, height: down.max - down.min)
        transform = AffineTransform(m11: t.m11, m12: -t.m12, m21: -t.m21, m22: t.m22,
                                    tX: t.m21 * edges.height - across.min, tY: size.height + down.min - t.m22 * edges.height)
    }

    var isIdentity: Bool { transform == AffineTransform() }

    static func upward(_ t: AffineTransform, _ edges: CGSize, in size: CGSize) -> AffineTransform {
        AffineTransform(m11: t.m11, m12: -t.m12, m21: -t.m21, m22: t.m22, tX: t.tX + t.m21 * edges.height, tY: size.height - t.tY - t.m22 * edges.height)
    }
}

private struct MediaColorWeights {
    let red, green, blue: Double
    let luma, chroma: Double
    let base: Int

    init(_ look: PlatformVideoFrame.Look) {
        (red, blue) = look.matrix == .bt709 ? (0.2126, 0.0722) : (0.299, 0.114)
        green = 1 - red - blue
        (luma, chroma, base) = look.isFullRange ? (1, 1, 0) : (219.0 / 255, 224.0 / 255, 16)
    }

    static func fixed(_ value: Double) -> Int { Int((value * 65536).rounded()) }
}

extension PlatformVideoFrame {
    func turned(by transform: AffineTransform) -> PlatformVideoFrame? {
        let isUpright = transform.m12 == 0 && transform.m21 == 0
        let across = isUpright ? transform.m11 : transform.m21, down = isUpright ? transform.m22 : transform.m12
        guard abs(across) == 1, abs(down) == 1, isUpright || (transform.m11 == 0 && transform.m22 == 0) else { return nil }
        if isUpright, across > 0, down > 0 { return self }
        guard width.isMultiple(of: 2), height.isMultiple(of: 2) else { return nil }
        var result: [UInt8] = []
        result.reserveCapacity(planes.count)
        let luma = width * height
        for (start, row, rows) in [(0, width, height), (luma, width / 2, height / 2), (luma + luma / 4, width / 2, height / 2)] {
            let edges = isUpright ? (row, rows) : (rows, row), steps = isUpright ? (1, row) : (row, 1)
            let step = across > 0 ? steps.0 : -steps.0, line = down > 0 ? steps.1 : -steps.1
            let first = start + (across > 0 ? 0 : (edges.0 - 1) * steps.0) + (down > 0 ? 0 : (edges.1 - 1) * steps.1)
            for y in 0 ..< edges.1 {
                var index = first + y * line
                for _ in 0 ..< edges.0 {
                    result.append(planes[index])
                    index += step
                }
            }
        }
        return PlatformVideoFrame(width: isUpright ? width : height, height: isUpright ? height : width, look: look, planes: result)
    }

    var image: PlatformImage? {
        let weights = MediaColorWeights(look)
        let gain = MediaColorWeights.fixed(1 / weights.luma), base = weights.base
        let red = MediaColorWeights.fixed(2 * (1 - weights.red) / weights.chroma), blue = MediaColorWeights.fixed(2 * (1 - weights.blue) / weights.chroma)
        let greenRed = MediaColorWeights.fixed(2 * (1 - weights.red) * weights.red / weights.green / weights.chroma)
        let greenBlue = MediaColorWeights.fixed(2 * (1 - weights.blue) * weights.blue / weights.green / weights.chroma)
        func byte(_ value: Int) -> UInt8 { UInt8(min(255, max(0, (value + 32768) >> 16))) }
        let row = (width + 1) / 2, u = width * height, v = u + row * ((height + 1) / 2)
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        var target = 0
        for y in 0 ..< height {
            let chroma = y / 2 * row
            for x in 0 ..< width {
                let luma = (Int(planes[y * width + x]) - base) * gain
                let cb = Int(planes[u + chroma + x / 2]) - 128, cr = Int(planes[v + chroma + x / 2]) - 128
                bytes[target] = byte(luma + cr * red)
                bytes[target + 1] = byte(luma - cr * greenRed - cb * greenBlue)
                bytes[target + 2] = byte(luma + cb * blue)
                target += 4
            }
        }
        return PlatformImage(width: width, height: height, pixels: PlatformPixels(premultipliedRGBA: Data(bytes)))
    }

    init?(_ image: PlatformImage, look: Look = Look()) {
        let width = image.width, height = image.height
        guard Self.bytes(width: width, height: height) > 0, let pixels = image.pixels?.converted(to: .sRGB) else { return nil }
        let bytes = [UInt8](pixels.premultipliedRGBA)
        guard bytes.count == width * height * 4 else { return nil }
        let weights = MediaColorWeights(look), half = 32768
        let luma = [weights.red, weights.green, weights.blue].map { MediaColorWeights.fixed($0 * weights.luma) }
        let across = MediaColorWeights.fixed(weights.chroma / 2 / (1 - weights.blue)), down = MediaColorWeights.fixed(weights.chroma / 2 / (1 - weights.red))
        let tint = (weights.red, weights.green, weights.blue)
        let share = (MediaColorWeights.fixed(tint.0), MediaColorWeights.fixed(tint.1), MediaColorWeights.fixed(tint.2))
        var planes = [UInt8]()
        planes.reserveCapacity(Self.bytes(width: width, height: height))
        for i in stride(from: 0, to: bytes.count, by: 4) {
            let sum = Int(bytes[i]) * luma[0] + Int(bytes[i + 1]) * luma[1] + Int(bytes[i + 2]) * luma[2]
            planes.append(UInt8(min(255, weights.base + (sum + half) >> 16)))
        }
        var cb = [UInt8](), cr = [UInt8]()
        for y in stride(from: 0, to: height, by: 2) {
            let next = min(y + 1, height - 1)
            for x in stride(from: 0, to: width, by: 2) {
                let side = min(x + 1, width - 1)
                var r = 0, g = 0, b = 0
                for i in [(y * width + x) * 4, (y * width + side) * 4, (next * width + x) * 4, (next * width + side) * 4] {
                    r += Int(bytes[i])
                    g += Int(bytes[i + 1])
                    b += Int(bytes[i + 2])
                }
                let gray = r * share.0 + g * share.1 + b * share.2
                func component(_ value: Int, _ scale: Int) -> UInt8 {
                    let difference = Double((value << 16) - gray) / 65536 / 4 * Double(scale) / 65536
                    return UInt8(min(255, max(0, 128 + Int(difference.rounded()))))
                }
                cb.append(component(b, across))
                cr.append(component(r, down))
            }
        }
        self.init(width: width, height: height, look: look, planes: planes + cb + cr)
    }
}
