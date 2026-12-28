import Foundation
import TelegramRust

public struct UniqueGiftPixels: Equatable {
    public let width: Int
    public let height: Int
    public let bytesPerRow: Int
    public let bgra: [UInt8]
}

public enum UniqueGiftBackgroundRenderer {
    public typealias ColorConversion = (SIMD3<Double>) -> SIMD3<Double>

    public static let glyphPixelSize: Int = 96

    static func alignedRow(_ width: Int) -> Int { (width * 4 + 63) & ~63 }

    static func components(_ rgb: UInt32) -> SIMD3<Double> {
        SIMD3(Double((rgb >> 16) & 0xff), Double((rgb >> 8) & 0xff), Double(rgb & 0xff)) / 255
    }

    public static func render(geometry: UniqueGiftBackgroundGeometry, colors: UniqueGiftColors, glyph: UniqueGiftGlyphMask?, scale: CGFloat, placeholder: Bool = false, convert: ColorConversion = { $0 }) -> UniqueGiftPixels? {
        let scaledW = Double(geometry.size.width) * Double(scale)
        let scaledH = Double(geometry.size.height) * Double(scale)
        guard scaledW.isFinite, scaledH.isFinite, scaledW > 0, scaledH > 0, scaledW < Double(Int.max / 4), scaledH < Double(Int.max / 4) else { return nil }
        let width = Int(scaledW.rounded(.up)), height = Int(scaledH.rounded(.up))
        guard width > 0, height > 0 else { return nil }
        let bytesPerRow = alignedRow(width)
        let (totalBytes, overflow) = bytesPerRow.multipliedReportingOverflow(by: height)
        guard !overflow else { return nil }
        let layers = UniqueGiftBackgroundLayers(geometry: geometry, colors: colors, hasGlyph: glyph != nil, placeholder: placeholder)
        let radial = layers.gradients.first(where: { $0.glyphMask == nil && $0.stops.count >= 2 })
        let patternLayer = glyph != nil ? layers.gradients.first(where: { $0.glyphMask != nil && !$0.stops.isEmpty }) : nil
        var flags: UInt64 = 0
        if layers.fill != nil { flags |= 1 }
        if radial != nil { flags |= 2 }
        if patternLayer != nil { flags |= 4 }
        var input: [UInt8] = []
        func push(_ v: UInt64) {
            for shift in stride(from: 0, to: 64, by: 8) { input.append(UInt8(truncatingIfNeeded: v >> shift)) }
        }
        func push(_ v: Double) { push(v.bitPattern) }
        func push(_ v: CGFloat) { push(Double(v).bitPattern) }
        func push(_ c: SIMD3<Double>) { push(c.x); push(c.y); push(c.z) }
        func push(_ e: UniqueGiftEllipse, _ clip: CGRect) {
            push(e.center.x); push(e.center.y); push(e.radii.width); push(e.radii.height)
            push(clip.left); push(clip.top); push(clip.size.width); push(clip.size.height)
        }
        push(flags)
        push(geometry.size.width); push(geometry.size.height); push(scale); push(layers.cornerRadius)
        if let fill = layers.fill { push(convert(components(fill))) }
        if let radial, let first = radial.stops.first, let last = radial.stops.last {
            push(radial.ellipse, radial.clip)
            let from = components(first.rgb), to = components(last.rgb)
            for stop in 0 ... 16 { push(convert(from + (to - from) * (Double(stop) / 16.0))) }
        }
        if let patternLayer, let items = patternLayer.glyphMask, let glyph, let first = patternLayer.stops.first {
            push(patternLayer.ellipse, patternLayer.clip)
            push(convert(components(first.rgb)))
            push(first.alpha); push(items.first?.alpha ?? UniqueGiftBackgroundGeometry.patternGlyphAlpha)
            push(UInt64(glyph.width)); push(UInt64(glyph.height)); push(UInt64(items.count))
            for item in items {
                push(item.frame.left); push(item.frame.top); push(item.frame.size.width); push(item.frame.size.height)
            }
            input.append(contentsOf: glyph.alpha)
        }
        var bgra = [UInt8](repeating: 0, count: totalBytes)
        guard telegram_gift_background_render(0, input, input.count, &bgra, bgra.count) == TELEGRAM_RUST_DONE else { return nil }
        return UniqueGiftPixels(width: width, height: height, bytesPerRow: bytesPerRow, bgra: bgra)
    }
}
