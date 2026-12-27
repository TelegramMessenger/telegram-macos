import Foundation
import TelegramRust

public struct UniqueGiftPixels: Equatable {
    public let width: Int
    public let height: Int
    public let bytesPerRow: Int
    public let bgra: [UInt8]

    public init(width: Int, height: Int, bytesPerRow: Int, bgra: [UInt8]) {
        (self.width, self.height, self.bytesPerRow, self.bgra) = (width, height, bytesPerRow, bgra)
    }
}

public enum UniqueGiftBackgroundRenderer {
    public typealias ColorConversion = (SIMD3<Double>) -> SIMD3<Double>

    public static let glyphPixelSize: Int = 96

    static func alignedRow(_ width: Int) -> Int { (width * 4 + 63) & ~63 }

    public static func render(geometry: UniqueGiftBackgroundGeometry, colors: UniqueGiftColors, glyph: UniqueGiftGlyphMask?, scale: CGFloat, placeholder: Bool = false, convert: ColorConversion = { $0 }) -> UniqueGiftPixels? {
        let across = (geometry.size.width * scale).rounded(.up), down = (geometry.size.height * scale).rounded(.up)
        guard across > 0, down > 0, across <= 4096, down <= 4096, across * down <= 8_388_608 else { return nil }
        let width = Int(across), height = Int(down), bytesPerRow = alignedRow(width)
        var input = list(UniqueGiftBackgroundLayers(geometry: geometry, colors: colors, hasGlyph: glyph != nil, placeholder: placeholder), scale: scale, convert: convert)
        let glyphSize = glyph.map { UInt64($0.width) << 32 | UInt64($0.height) } ?? 0
        if let glyph { input += glyph.alpha }
        var bgra = [UInt8](repeating: 0, count: bytesPerRow * height)
        guard telegram_gift_background(glyphSize, input, input.count, &bgra, bgra.count) == TELEGRAM_RUST_DONE else { return nil }
        return UniqueGiftPixels(width: width, height: height, bytesPerRow: bytesPerRow, bgra: bgra)
    }

    private static func components(_ rgb: UInt32) -> SIMD3<Double> {
        SIMD3(Double((rgb >> 16) & 0xff), Double((rgb >> 8) & 0xff), Double(rgb & 0xff)) / 255
    }

    private static func list(_ layers: UniqueGiftBackgroundLayers, scale: CGFloat, convert: ColorConversion) -> [UInt8] {
        let gradient = layers.gradients.first { $0.glyphMask == nil }, pattern = layers.gradients.first { $0.glyphMask != nil }
        var list: [UInt8] = []
        list.reserveCapacity(8 * (82 + 4 * (pattern?.glyphMask?.count ?? 0)) + (pattern == nil ? 0 : glyphPixelSize * glyphPixelSize))
        list.add(layers.bounds.size.width, layers.bounds.size.height, scale, layers.cornerRadius)
        list.add(layers.fill == nil ? 0 : 1, gradient == nil ? 0 : 1, pattern == nil ? 0 : 1)
        if let fill = layers.fill { list.add(convert(components(fill))) }
        if let gradient, let first = gradient.stops.first, let last = gradient.stops.last {
            let from = components(first.rgb), to = components(last.rgb)
            list.add(gradient)
            for step in 0 ... 16 { list.add(convert(from + (to - from) * (Double(step) / 16))) }
        }
        if let pattern, let stop = pattern.stops.first, let items = pattern.glyphMask, let item = items.first {
            list.add(pattern)
            list.add(convert(components(stop.rgb)))
            list.add(stop.alpha, item.alpha)
            for item in items { list.add(item.frame) }
        }
        return list
    }
}

private extension Array where Element == UInt8 {
    mutating func add(_ values: CGFloat...) {
        for value in values {
            let bits = Double(value).bitPattern
            for shift in stride(from: 0, to: 64, by: 8) { append(UInt8(truncatingIfNeeded: bits >> shift)) }
        }
    }
    mutating func add(_ color: SIMD3<Double>) { add(CGFloat(color.x), CGFloat(color.y), CGFloat(color.z)) }
    mutating func add(_ rect: CGRect) { add(rect.origin.x, rect.origin.y, rect.size.width, rect.size.height) }
    mutating func add(_ layer: UniqueGiftGradientLayer) {
        add(layer.ellipse.center.x, layer.ellipse.center.y, layer.ellipse.radii.width, layer.ellipse.radii.height)
        add(layer.clip)
    }
}
