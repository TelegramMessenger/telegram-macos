import Foundation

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
        let width = Int((geometry.size.width * scale).rounded(.up)), height = Int((geometry.size.height * scale).rounded(.up))
        guard width > 0, height > 0 else { return nil }
        let layers = UniqueGiftBackgroundLayers(geometry: geometry, colors: colors, hasGlyph: glyph != nil, placeholder: placeholder)
        let canvas = RasterCanvas(width: width, height: height, scale: scale)
        let fill = layers.fill.map { RasterPaint(fill: $0, bounds: layers.bounds, canvas: canvas, convert: convert) }
        let paints = (fill.map { [$0] } ?? []) + layers.gradients.map { RasterPaint($0, glyph: glyph, canvas: canvas, convert: convert) }
        let bytesPerRow = alignedRow(width)
        var bgra = [UInt8](repeating: 0, count: bytesPerRow * height)
        var line = [UInt32](repeating: 0, count: width)
        var mask = [Float](repeating: 0, count: width)
        for row in 0 ..< height {
            let shape = RoundedRow(row, size: canvas.scaled(layers.bounds).size, radius: layers.cornerRadius * scale)
            for x in line.indices { line[x] = 0 }
            for paint in paints where paint.rows.contains(row) {
                paint.blend(into: &line, row: row, shape: shape, mask: &mask)
            }
            var position = row * bytesPerRow
            for pixel in line {
                bgra[position] = UInt8(truncatingIfNeeded: pixel)
                bgra[position + 1] = UInt8(truncatingIfNeeded: pixel >> 8)
                bgra[position + 2] = UInt8(truncatingIfNeeded: pixel >> 16)
                bgra[position + 3] = UInt8(truncatingIfNeeded: pixel >> 24)
                position += 4
            }
        }
        return UniqueGiftPixels(width: width, height: height, bytesPerRow: bytesPerRow, bgra: bgra)
    }
}

private struct RasterCanvas {
    let width: Int
    let height: Int
    let scale: CGFloat

    func scaled(_ rect: CGRect) -> CGRect {
        CGRect(origin: CGPoint(x: rect.left * scale, y: rect.top * scale), size: CGSize(width: rect.size.width * scale, height: rect.size.height * scale))
    }
}

private struct RoundedRow {
    private static let samples: SIMD8<Float> = [0.0625, 0.1875, 0.3125, 0.4375, 0.5625, 0.6875, 0.8125, 0.9375]
    private var left = SIMD8<Float>()
    private var right = SIMD8<Float>()
    let solid: Range<Int>

    init(_ row: Int, size: CGSize, radius: CGFloat) {
        let y = Float(row) + Self.samples, width = Float(size.width), height = Float(size.height), radius = Float(radius)
        for sample in 0 ..< 8 where y[sample] < height {
            let depth = max(0, radius - min(y[sample], height - y[sample]))
            left[sample] = radius - (radius * radius - depth * depth).squareRoot()
            right[sample] = width - left[sample]
        }
        let start = Int(left.max().rounded(.up)), end = Int(right.min().rounded(.down))
        solid = start ..< max(start, end)
    }

    func coverage(_ x: Int) -> Float {
        if solid.contains(x) { return 1 }
        let start = Float(x)
        let overlap = pointwiseMin(right, SIMD8(repeating: start + 1)) - pointwiseMax(left, SIMD8(repeating: start))
        return pointwiseMax(overlap, SIMD8()).sum() / 8
    }
}

private struct RasterPaint {
    private static let steps = 1024
    private static let conversions = 16

    let rows: Range<Int>
    private let columns: Range<Int>
    private let clip: CGRect
    private let ramp: [SIMD4<Float>]
    private let packed: [UInt32]
    private let center: SIMD2<Float>
    private let slope: SIMD2<Float>
    private let glyphs: [PlacedGlyph]?

    private init(ramp: [SIMD4<Float>], clip: CGRect, center: SIMD2<Float>, slope: SIMD2<Float>, glyphs: [PlacedGlyph]?, canvas: RasterCanvas) {
        (self.ramp, self.clip, self.center, self.slope, self.glyphs) = (ramp, clip, center, slope, glyphs)
        packed = ramp.map(Self.pack)
        columns = PixelSpan.covering(clip.left, clip.right, limit: canvas.width)
        rows = PixelSpan.covering(clip.top, clip.bottom, limit: canvas.height)
    }

    init(fill: UInt32, bounds: CGRect, canvas: RasterCanvas, convert: UniqueGiftBackgroundRenderer.ColorConversion) {
        let color = SIMD4<Float>(SIMD4(convert(UniqueGiftBackgroundRenderer.components(fill)), 1) * 255)
        self.init(ramp: [color], clip: canvas.scaled(bounds), center: SIMD2(), slope: SIMD2(), glyphs: nil, canvas: canvas)
    }

    init(_ layer: UniqueGiftGradientLayer, glyph: UniqueGiftGlyphMask?, canvas: RasterCanvas, convert: UniqueGiftBackgroundRenderer.ColorConversion) {
        let ellipse = canvas.scaled(CGRect(origin: layer.ellipse.center, size: layer.ellipse.radii))
        let glyphs = layer.glyphMask.map { items in glyph.map { glyph in items.map { PlacedGlyph(glyph, frame: canvas.scaled($0.frame), alpha: $0.alpha, canvas: canvas) } } ?? [] }
        self.init(ramp: Self.ramp(layer.stops, convert: convert), clip: canvas.scaled(layer.clip), center: SIMD2(Float(ellipse.left), Float(ellipse.top)),
                  slope: SIMD2(1 / Float(ellipse.size.width), 1 / Float(ellipse.size.height)), glyphs: glyphs, canvas: canvas)
    }

    private static func ramp(_ stops: [UniqueGiftGradientStop], convert: UniqueGiftBackgroundRenderer.ColorConversion) -> [SIMD4<Float>] {
        guard let first = stops.first, let last = stops.last else { return [SIMD4](repeating: SIMD4(), count: steps + 1) }
        let from = UniqueGiftBackgroundRenderer.components(first.rgb), to = UniqueGiftBackgroundRenderer.components(last.rgb)
        let converted = (0 ... conversions).map { convert(from + (to - from) * (Double($0) / Double(conversions))) }
        return (0 ... steps).map { step in
            let position = Double(step * conversions) / Double(steps), index = min(conversions - 1, Int(position))
            let color = converted[index] + (converted[index + 1] - converted[index]) * (position - Double(index))
            let alpha = Double(first.alpha) + Double(last.alpha - first.alpha) * Double(step) / Double(steps)
            return SIMD4<Float>(SIMD4(color * alpha, alpha) * 255)
        }
    }

    private static func pack(_ color: SIMD4<Float>) -> UInt32 {
        UInt32(color.w + 0.5) << 24 | UInt32(color.x + 0.5) << 16 | UInt32(color.y + 0.5) << 8 | UInt32(color.z + 0.5)
    }

    private static func unpack(_ pixel: UInt32) -> SIMD4<Float> {
        SIMD4(Float((pixel >> 16) & 0xff), Float((pixel >> 8) & 0xff), Float(pixel & 0xff), Float(pixel >> 24))
    }

    func blend(into line: inout [UInt32], row: Int, shape: RoundedRow, mask: inout [Float]) {
        let vertical = PixelSpan.coverage(row, clip.top, clip.bottom)
        let isSolid = slope == SIMD2()
        let dy = isSolid ? 0 : (Float(row) + 0.5 - center.y) * slope.y
        let square = dy * dy
        func step(_ x: Int) -> Int {
            let dx = (Float(x) + 0.5 - center.x) * slope.x
            return Int(min(1, (dx * dx + square).squareRoot()) * Float(Self.steps) + 0.5)
        }
        func blend(_ x: Int, _ coverage: Float) {
            let color = (isSolid ? ramp[0] : ramp[step(x)]) * coverage
            line[x] = Self.pack(color + Self.unpack(line[x]) * (1 - color.w / 255))
        }
        if let glyphs = glyphs {
            for x in columns { mask[x] = 0 }
            for glyph in glyphs { glyph.screen(onto: &mask, row: row) }
            for x in columns where mask[x] > 0 { blend(x, mask[x] * vertical * shape.coverage(x) * PixelSpan.coverage(x, clip.left, clip.right)) }
            return
        }
        let inner = vertical < 1 ? columns.lowerBound ..< columns.lowerBound : shape.solid.clamped(to: PixelSpan.inside(clip.left, clip.right, columns))
        for x in columns.lowerBound ..< inner.lowerBound { blend(x, vertical * shape.coverage(x) * PixelSpan.coverage(x, clip.left, clip.right)) }
        if isSolid {
            for x in inner { line[x] = packed[0] }
        } else {
            for x in inner { line[x] = packed[step(x)] }
        }
        for x in inner.upperBound ..< columns.upperBound { blend(x, vertical * shape.coverage(x) * PixelSpan.coverage(x, clip.left, clip.right)) }
    }
}

enum PixelSpan {
    static func covering(_ start: CGFloat, _ end: CGFloat, limit: Int) -> Range<Int> {
        let first = min(limit, max(0, Int(start.rounded(.down))))
        return first ..< max(first, min(limit, Int(end.rounded(.up))))
    }

    static func inside(_ start: CGFloat, _ end: CGFloat, _ columns: Range<Int>) -> Range<Int> {
        let first = min(columns.upperBound, max(columns.lowerBound, Int(start.rounded(.up))))
        return first ..< max(first, min(columns.upperBound, Int(end.rounded(.down))))
    }

    static func coverage(_ pixel: Int, _ start: CGFloat, _ end: CGFloat) -> Float {
        Float(max(0, min(end, CGFloat(pixel + 1)) - max(start, CGFloat(pixel))))
    }
}

private struct PlacedGlyph {
    private let alpha: Float
    private let columns: Range<Int>
    private let rows: GlyphResampling
    private let firstRow: Int
    private let samples: [Float]

    init(_ glyph: UniqueGiftGlyphMask, frame: CGRect, alpha: CGFloat, canvas: RasterCanvas) {
        let horizontal = GlyphResampling(from: frame.left, length: frame.size.width, count: glyph.width, limit: canvas.width)
        rows = GlyphResampling(from: frame.top, length: frame.size.height, count: glyph.height, limit: canvas.height)
        columns = horizontal.pixels
        self.alpha = Float(alpha)
        guard !rows.pixels.isEmpty, !columns.isEmpty else {
            firstRow = 0
            samples = []
            return
        }
        var minRow = glyph.height
        var maxRow = -1
        for tap in rows.taps where !tap.weights.isEmpty {
            let start = tap.start
            let end = start + tap.weights.count - 1
            if start < minRow { minRow = start }
            if end > maxRow { maxRow = end }
        }
        guard minRow <= maxRow else {
            firstRow = 0
            samples = []
            return
        }
        firstRow = minRow
        let columnCount = columns.count
        var built: [Float] = []
        built.reserveCapacity((maxRow - minRow + 1) * columnCount)
        for y in minRow ... maxRow {
            let rowOffset = y * glyph.width
            for tap in horizontal.taps {
                var position = rowOffset + tap.start
                var sum: Float = 0
                for weight in tap.weights {
                    sum += Float(glyph.alpha[position]) * weight
                    position += 1
                }
                built.append(sum / 255)
            }
        }
        samples = built
    }

    func screen(onto mask: inout [Float], row: Int) {
        guard !samples.isEmpty, rows.pixels.contains(row) else { return }
        let tap = rows.taps[row - rows.pixels.lowerBound]
        guard !tap.weights.isEmpty else { return }
        let columnCount = columns.count
        let baseOffset = (tap.start - firstRow) * columnCount
        for column in 0 ..< columnCount {
            var position = baseOffset + column
            var sum: Float = 0
            for weight in tap.weights {
                sum += samples[position] * weight
                position += columnCount
            }
            let x = columns.lowerBound + column
            mask[x] += sum * alpha * (1 - mask[x])
        }
    }
}

private struct GlyphResampling {
    let pixels: Range<Int>
    let taps: [(start: Int, weights: [Float])]

    init(from start: CGFloat, length: CGFloat, count: Int, limit: Int) {
        guard start.isFinite, length.isFinite, length > 0, count > 0, limit > 0 else {
            pixels = 0 ..< 0
            taps = []
            return
        }
        let ratio = CGFloat(count) / length, reach = max(1, ratio)
        pixels = PixelSpan.covering(start, start + length, limit: limit)
        taps = pixels.map { pixel in
            let center = (CGFloat(pixel) + 0.5 - start) * ratio - 0.5
            let lower = Int((center - reach).rounded(.up))
            let upper = Int((center + reach).rounded(.down))
            guard lower <= upper else { return (0, []) }
            let sources = lower ... upper
            let weights = sources.map { reach - abs(CGFloat($0) - center) }
            let total = weights.reduce(0, +)
            guard total > 0 else { return (0, []) }
            let inside = sources.clamped(to: 0 ... count - 1)
            return (inside.lowerBound, inside.map { sources.contains($0) ? Float(weights[$0 - sources.lowerBound] / total) : 0 })
        }
    }
}
