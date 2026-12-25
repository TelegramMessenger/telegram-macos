import Foundation
import LoomCore
import LoomUI

final class LockdownPainter: SpriteProgram {
    struct Caption: SpriteMask {
        let picture: LoomPixelImage
        let pixels: [UInt8]
        let rect: CGRect

        init?(picture: LoomPixelImage, rect: CGRect) {
            guard let pixels = LoomBitmap.packedRows(picture) else { return nil }
            (self.picture, self.pixels, self.rect) = (picture, pixels, rect)
        }

        func sample(_ x: Float, _ y: Float) -> SIMD4<Float> {
            let across = min(max(x * Float(picture.width) - 0.5, 0), Float(picture.width - 1)), down = min(max(y * Float(picture.height) - 0.5, 0), Float(picture.height - 1))
            let column = Int(across), row = Int(down), right = min(column + 1, picture.width - 1), below = min(row + 1, picture.height - 1)
            func texel(_ x: Int, _ y: Int) -> SIMD4<Float> {
                let at = (y * picture.width + x) * 4
                return SIMD4(Float(pixels[at]), Float(pixels[at + 1]), Float(pixels[at + 2]), Float(pixels[at + 3])) / 255
            }
            let part = across - Float(column), upper = texel(column, row) * (1 - part) + texel(right, row) * part, lower = texel(column, below) * (1 - part) + texel(right, below) * part
            return upper + (lower - upper) * (down - Float(row))
        }
    }

    private static func hash(_ n: Float) -> Float { fract(sin(n * 127.1) * 43758.5453) }
    private static func fract(_ value: Float) -> Float { value - value.rounded(.down) }
    private static func mix(_ a: Float, _ b: Float, _ part: Float) -> Float { a + (b - a) * part }
    private static func smoothstep(_ low: Float, _ high: Float, _ x: Float) -> Float {
        let t = min(max((x - low) / (high - low), 0), 1)
        return t * t * (3 - 2 * t)
    }

    private static func noise(_ x: Float, _ y: Float) -> Float {
        let i = x.rounded(.down), j = y.rounded(.down), corner = i + j * 57, below = i + (j + 1) * 57
        let across = smoothstep(0, 1, x - i), down = smoothstep(0, 1, y - j)
        return mix(mix(hash(corner), hash(i + 1 + j * 57), across), mix(hash(below), hash(i + 1 + (j + 1) * 57), across), down)
    }

    private static func pixels(_ uniforms: SpriteUniforms) -> (width: Int, height: Int)? {
        let width = (uniforms.1.x * uniforms.1.z).rounded(), height = (uniforms.1.y * uniforms.1.z).rounded()
        guard width >= 1, height >= 1, width <= 8192, height <= 8192 else { return nil }
        return (Int(width), Int(height))
    }

    static func shimmerCenter(_ time: Float) -> Float {
        let phase = fract(time / 1.6)
        var low: Float = 0, high: Float = 1
        for _ in 0 ..< 10 {
            let t = (low + high) * 0.5, rest = 1 - t
            if 3 * rest * t * t * 0.58 + 3 * rest * rest * t * 0.42 + t * t * t < phase { low = t } else { high = t }
        }
        return mix(-0.3, 1.3, smoothstep(0, 1, (low + high) * 0.5))
    }

    static func track(_ values: [SIMD4<Float>], caption: Caption?, uniforms: SpriteUniforms) -> LoomPixelImage? {
        guard values.count >= 242, let (columns, rows) = pixels(uniforms) else { return nil }
        let (color, view, place, _) = uniforms, state = values[0], width = view.x, height = view.y - 48, still = state.w > 0
        let ink = SIMD4(color.z, color.y, color.x, 1), wear = (1 - state.w) * smoothstep(0, 0.03, state.z), center = shimmerCenter(view.w)
        var pixels = [UInt8](repeating: 0, count: columns * rows * 4)
        for row in 0 ..< rows {
            let y = (Float(rows - row) - 0.5) / view.z - 24, beside = abs(y - height * 0.5), line = (y - place.y) / max(place.w, 1)
            guard beside < height * 0.5 + 0.5 else { continue }
            let edge = state.x + (noise(y * 0.32, state.y * 9) - 0.5) * 9 * wear
            var last = -1, grown: Float = 1
            for column in 0 ..< columns {
                let x = (Float(column) + 0.5) / view.z, strip = Int(min(max(x / width * 120, 0), 119))
                if strip != last {
                    let restoration = values[122 + strip]
                    last = strip
                    grown = restoration.y > 0 && state.w == 0 ? smoothstep(0.2, 0.32, state.y - restoration.x - hash((y * 0.5).rounded(.down) + Float(strip)) * 0.045) : 1
                }
                var mask = grown
                if state.z != 0 {
                    guard x - edge > -2.2 else { continue }
                    if x - edge < 2.2 { mask *= smoothstep(-0.7, 0.7, x - edge - (noise(x * 1.8 + state.y * 15, y * 1.8 + state.y * 15) - 0.5) * 3 * wear) }
                }
                let outside = max(abs(x - width * 0.5) - (width - height) * 0.5, 0)
                var shown = ink * ((1 - smoothstep(-0.5, 0.5, (outside * outside + beside * beside).squareRoot() - height * 0.5)) * mask)
                let along = (x - place.x) / max(place.z, 1)
                if let caption, line >= 0, line <= 1, along >= 0, along <= 1 {
                    let light: Float = still ? 1 : mix(0.35, 1, max(0, 1 - abs(along - center) / 0.3)), text = caption.sample(along, 1 - line) * (mask * light)
                    shown = text + shown * (1 - text.w)
                }
                put(shown, at: (row * columns + column) * 4, in: &pixels)
            }
        }
        return LoomPixelImage(width: columns, height: rows, bytesPerRow: columns * 4, pixels: pixels)
    }

    static func grains(_ instances: [Float], uniforms: SpriteUniforms) -> (image: LoomPixelImage, frame: CGRect)? {
        guard let (columns, rows) = pixels(uniforms), instances.count.isMultiple(of: 8) else { return nil }
        let (color, view, _, place) = uniforms, scale = view.z
        func across(_ x: Float) -> Float { smoothstep(4, 20, x) * smoothstep(4, 20, view.x - x) }
        func up(_ y: Float) -> Float { smoothstep(4, 28, y) * smoothstep(8, 40, view.y - y) }
        let seen: [(x: Float, y: Float, radius: Float, corners: SIMD4<Float>, gray: Float)] = stride(from: 0, to: instances.count, by: 8).compactMap { at in
            let x = place.x + instances[at], y = place.y + instances[at + 1], radius = instances[at + 2], alpha = instances[at + 3]
            guard alpha > 0, radius > 0 else { return nil }
            let (left, right, low, high) = (across(x - radius), across(x + radius), up(y - radius), up(y + radius)), corners = SIMD4(left * low, right * low, left * high, right * high) * alpha
            return corners.max() > 0 ? (x * scale, Float(rows) - y * scale, radius * scale, corners, mix(color.x, color.x > 0.5 ? 0.52 : 0.8, instances[at + 4])) : nil
        }
        guard let first = seen.first else { return nil }
        var (left, right, top, bottom) = (first.x, first.x, first.y, first.y), reach: Float = 0
        for grain in seen { (left, right, top, bottom, reach) = (min(left, grain.x), max(right, grain.x), min(top, grain.y), max(bottom, grain.y), max(reach, grain.radius)) }
        let start = (x: max(0, Int(left - reach)), y: max(0, Int(top - reach))), end = (x: min(columns, Int(right + reach) + 1), y: min(rows, Int(bottom + reach) + 1)), width = end.x - start.x
        guard width > 0, end.y > start.y else { return nil }
        var pixels = [UInt8](repeating: 0, count: width * (end.y - start.y) * 4)
        for grain in seen {
            for row in max(start.y, Int(grain.y - grain.radius)) ..< min(end.y, Int(grain.y + grain.radius) + 1) {
                for column in max(start.x, Int(grain.x - grain.radius)) ..< min(end.x, Int(grain.x + grain.radius) + 1) {
                    let x = (Float(column) + 0.5 - grain.x) / grain.radius, y = (grain.y - Float(row) - 0.5) / grain.radius, right = (x + 1) / 2, high = (y + 1) / 2, fades = grain.corners
                    let fade = right + high <= 1 ? fades.x + (fades.y - fades.x) * right + (fades.z - fades.x) * high : fades.w + (fades.z - fades.w) * (1 - right) + (fades.y - fades.w) * (1 - high)
                    let alpha = fade * (1 - smoothstep(0.4, 1, (x * x + y * y).squareRoot()))
                    if alpha > 0 { put(SIMD4(grain.gray, grain.gray, grain.gray, 1) * alpha, at: ((row - start.y) * width + column - start.x) * 4, in: &pixels) }
                }
            }
        }
        let points = CGFloat(scale), frame = CGRect(x: CGFloat(start.x) / points, y: CGFloat(start.y) / points, width: CGFloat(width) / points, height: CGFloat(end.y - start.y) / points)
        return LoomPixelImage(width: width, height: end.y - start.y, bytesPerRow: width * 4, pixels: pixels).map { ($0, frame) }
    }

    private static func put(_ color: SIMD4<Float>, at place: Int, in pixels: inout [UInt8]) {
        for channel in 0 ..< 4 { pixels[place + channel] = UInt8(min(255, (color[channel] * 255 + Float(pixels[place + channel]) * (1 - color.w)).rounded())) }
    }

    func mask(_ label: LoomCoreTextBackend.Label, rect: CGRect, scale: CGFloat) -> SpriteMask? {
        guard scale > 0, scale.isFinite, !rect.isEmpty, !rect.isInfinite else { return nil }
        return label.picture(size: rect.size, at: CGPoint(x: 0, y: rect.height - label.size.height), scale: scale).flatMap { Caption(picture: $0, rect: rect) }
    }

    func draw(on background: SpriteSurface, overlay: SpriteSurface, mask: SpriteMask?, values: [SIMD4<Float>], instances: [Float],
              uniforms: SpriteUniforms, overlayUniforms: () -> SpriteUniforms) -> (() -> LoomPixelImage?)? {
        guard let background = background as? PortableSurface, let overlay = overlay as? PortableSurface, let track = Self.track(values, caption: mask as? Caption, uniforms: uniforms) else { return nil }
        background.show(track, in: CGRect(origin: .zero, size: background.boundsSize))
        let grains = Self.grains(instances, uniforms: overlayUniforms())
        overlay.show(grains?.image, in: grains?.frame ?? .zero)
        return { track }
    }
}
