import Foundation

final class SvgTexture {
    let width: Int, height: Int
    let pixels: [SIMD4<UInt8>]
    private let hold: SvgHold

    init?(width: Int, height: Int, store: SvgStore, _ pixel: (Int) -> SIMD4<UInt8>) {
        guard width > 0, height > 0, store.allows(pixels: width * height), let hold = store.hold(width * height * 4) else { return nil }
        (self.width, self.height, self.hold) = (width, height, hold)
        pixels = (0 ..< width * height).map(pixel)
    }

    convenience init?(_ image: SvgRasterImage, store: SvgStore) {
        self.init(width: image.width, height: image.height, store: store) { place in
            let start = place / image.width * image.bytesPerRow + place % image.width * 4
            return SIMD4(image.pixels[start], image.pixels[start + 1], image.pixels[start + 2], image.pixels[start + 3])
        }
    }

    func half(_ store: SvgStore) -> SvgTexture? {
        func taps(_ index: Int, _ count: Int) -> [(place: Int, weight: UInt32)] { (count == 1 ? [4] : count % 2 == 0 ? [2, 2] : [1, 2, 1]).enumerated().map { (index * 2 + $0, $1) } }
        let size = (width: max(1, width / 2), height: max(1, height / 2)), columns = (0 ..< size.width).map { taps($0, width) }, rows = (0 ..< size.height).map { taps($0, height) }
        guard store.allows(pixels: width * height) else { return nil }
        return SvgTexture(width: size.width, height: size.height, store: store) { place in
            var sum = SIMD4<UInt32>(repeating: 8)
            for (row, high) in rows[place / size.width] {
                for (column, wide) in columns[place % size.width] { sum &+= SIMD4<UInt32>(truncatingIfNeeded: self.pixels[row * self.width + column]) &* (high &* wide) }
            }
            return SIMD4<UInt8>(truncatingIfNeeded: sum &>> 4)
        }
    }
}

struct SvgTextureInk {
    private let texture: SvgTexture, opacity: Float
    private let repeats: Bool, isSmooth: Bool
    private let origin: SvgPoint, across: SvgPoint, down: SvgPoint
    var cost: Int { isSmooth ? 12 : 4 }

    init?(_ texture: SvgTexture, _ matrix: AffineTransform, opacity: Float, repeats: Bool = false, isSmooth: Bool = true) {
        guard let back = matrix.svgInverse else { return nil }
        (self.texture, self.opacity, self.repeats) = (texture, opacity, repeats)
        (across, down) = (SvgPoint(Double(back.m11), Double(back.m12)), SvgPoint(Double(back.m21), Double(back.m22)))
        let start = SvgPoint(Double(back.tX), Double(back.tY)) + (across + down) / 2, isPlain = across == SvgPoint(1, 0) && down == SvgPoint(0, 1) && start.x == start.x.rounded(.down) + 0.5 && start.y == start.y.rounded(.down) + 0.5
        self.isSmooth = isSmooth && !isPlain
        origin = self.isSmooth ? start - 0.5 : start
    }

    func color(_ column: Int, _ row: Int) -> SIMD4<Float> {
        let point = origin + across * Double(column) + down * Double(row)
        guard abs(point.x) < 1e15, abs(point.y) < 1e15 else { return .zero }
        let left = point.x.rounded(.down), top = point.y.rounded(.down), x = Int(left), y = Int(top)
        guard isSmooth else { return pixel(x, y) * opacity }
        let part = SIMD2(Float(point.x - left), Float(point.y - top))
        let upper = pixel(x, y) * (1 - part.x) + pixel(x + 1, y) * part.x, lower = pixel(x, y + 1) * (1 - part.x) + pixel(x + 1, y + 1) * part.x
        return (upper * (1 - part.y) + lower * part.y) * opacity
    }

    private func pixel(_ x: Int, _ y: Int) -> SIMD4<Float> {
        func place(_ index: Int, _ count: Int) -> Int {
            if index >= 0, index < count { return index }
            guard repeats else { return max(0, min(count - 1, index)) }
            let rest = index % count
            return rest < 0 ? rest + count : rest
        }
        let value = texture.pixels[place(y, texture.height) * texture.width + place(x, texture.width)]
        return SIMD4(Float(value.x), Float(value.y), Float(value.z), Float(value.w)) / 255
    }
}

extension AffineTransform {
    var svgInverse: AffineTransform? { inverted().flatMap { back in [back.m11, back.m12, back.m21, back.m22, back.tX, back.tY].allSatisfy(\.isFinite) ? back : nil } }
}
