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
        let glyphSource = glyph.map(GlyphAlphaSource.init)
        let fill = layers.fill.map { RasterPaint(fill: $0, bounds: layers.bounds, canvas: canvas, convert: convert) }
        let paints = (fill.map { [$0] } ?? []) + layers.gradients.map { RasterPaint($0, glyph: glyphSource, canvas: canvas, convert: convert) }
        let bytesPerRow = alignedRow(width)
        var bgra = [UInt8](repeating: 0, count: bytesPerRow * height)
        var mask = [Float](repeating: 0, count: width)
        let boundsSize = canvas.scaled(layers.bounds).size
        let scaledRadius = layers.cornerRadius * scale
        let opaqueCover = paints.count >= 2 && paints[0].isSolidFill && paints[1].isOpaqueGradient ? paints[1] : nil
        #if compiler(>=6.4) && _endian(little)
        if #available(macOS 26.0, *) {
            renderAligned(height: height, rowWords: bytesPerRow >> 2, boundsSize: boundsSize, radius: scaledRadius, paints: paints, opaqueCover: opaqueCover, mask: &mask, into: &bgra)
            return UniqueGiftPixels(width: width, height: height, bytesPerRow: bytesPerRow, bgra: bgra)
        }
        #endif
        renderRows(width: width, height: height, bytesPerRow: bytesPerRow, boundsSize: boundsSize, radius: scaledRadius, paints: paints, opaqueCover: opaqueCover, mask: &mask, into: &bgra)
        return UniqueGiftPixels(width: width, height: height, bytesPerRow: bytesPerRow, bgra: bgra)
    }

    #if compiler(>=6.4) && _endian(little)
    @available(macOS 26.0, *)
    private static func renderAligned(height: Int, rowWords: Int, boundsSize: CGSize, radius: CGFloat, paints: [RasterPaint], opaqueCover: RasterPaint?, mask: inout [Float], into bgra: inout [UInt8]) {
        var span = bgra.mutableSpan
        var bytes = span.mutableBytes
        var words = MutableSpan<UInt32>(mutating: &bytes)
        let splitGlyphs = paints.count == 3 && paints[0].isSolidFill && paints[1].isOpaqueGradient && paints[2].hasGlyphs
        if splitGlyphs {
            var opaqueSpans = [Range<Int>](repeating: 0 ..< 0, count: height)
            let p0 = paints[0], p1 = paints[1], p2 = paints[2]
            for row in 0 ..< height {
                let shape = RoundedRow(row, size: boundsSize, radius: radius)
                let covered = p1.opaqueInner(row: row, shape: shape)
                opaqueSpans[row] = covered
                let rowStart = row * rowWords
                if p0.rows.contains(row) { p0.blend(into: &words, rowStart: rowStart, row: row, rowWords: rowWords, shape: shape, skipInner: covered, opaqueSpans: nil, mask: &mask) }
                if p1.rows.contains(row) { p1.blend(into: &words, rowStart: rowStart, row: row, rowWords: rowWords, shape: shape, skipInner: 0 ..< 0, opaqueSpans: opaqueSpans, mask: &mask) }
            }
            for row in p2.rows {
                let shape = RoundedRow(row, size: boundsSize, radius: radius)
                p2.blend(into: &words, rowStart: row * rowWords, row: row, rowWords: rowWords, shape: shape, skipInner: 0 ..< 0, opaqueSpans: nil, mask: &mask)
            }
            return
        }
        var opaqueSpans = opaqueCover != nil && paints.count == 2 ? [Range<Int>](repeating: 0 ..< 0, count: height) : nil
        for row in 0 ..< height {
            let shape = RoundedRow(row, size: boundsSize, radius: radius)
            let covered = opaqueCover?.opaqueInner(row: row, shape: shape) ?? (0 ..< 0)
            if opaqueSpans != nil { opaqueSpans![row] = covered }
            let rowStart = row * rowWords
            for (index, paint) in paints.enumerated() where paint.rows.contains(row) {
                paint.blend(into: &words, rowStart: rowStart, row: row, rowWords: rowWords, shape: shape, skipInner: index == 0 ? covered : (0 ..< 0), opaqueSpans: index == 1 ? opaqueSpans : nil, mask: &mask)
            }
        }
    }
    #endif

    private static func renderRows(width: Int, height: Int, bytesPerRow: Int, boundsSize: CGSize, radius: CGFloat, paints: [RasterPaint], opaqueCover: RasterPaint?, mask: inout [Float], into bgra: inout [UInt8]) {
        var line = [UInt32](repeating: 0, count: width)
        let plainMirror = opaqueCover != nil && paints.count == 2 ? paints[1].verticalMirrorSum : nil
        var opaqueSpans = plainMirror != nil ? [Range<Int>](repeating: 0 ..< 0, count: height) : nil
        for row in 0 ..< height {
            let shape = RoundedRow(row, size: boundsSize, radius: radius)
            let covered = opaqueCover?.opaqueInner(row: row, shape: shape) ?? (0 ..< 0)
            if opaqueSpans != nil { opaqueSpans![row] = covered }
            if let sumY = plainMirror, let spans = opaqueSpans {
                let mr = sumY - row
                if mr >= 0 && mr < row && spans[mr] == covered && shape.solid == RoundedRow(mr, size: boundsSize, radius: radius).solid {
                    let src = mr * bytesPerRow, dst = row * bytesPerRow
                    for b in 0 ..< (width * 4) { bgra[dst + b] = bgra[src + b] }
                    continue
                }
            }
            for x in 0 ..< width { line[x] = 0 }
            for (index, paint) in paints.enumerated() where paint.rows.contains(row) {
                paint.blend(into: &line, row: row, shape: shape, skipInner: index == 0 ? covered : (0 ..< 0), mask: &mask)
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
        let width = Float(size.width), height = Float(size.height), radius = Float(radius)
        let rowF = Float(row)
        if rowF + 0.9375 < height && (radius <= 0 || (rowF + 0.0625 >= radius && rowF + 0.9375 <= height - radius)) {
            right = SIMD8(repeating: width)
            solid = 0 ..< max(0, Int(width.rounded(.down)))
            return
        }
        let y = rowF + Self.samples
        for sample in 0 ..< 8 where y[sample] < height {
            let depth = max(0, radius - min(y[sample], height - y[sample]))
            left[sample] = radius - (radius * radius - depth * depth).squareRoot()
            right[sample] = width - left[sample]
        }
        let start = Int(left.max().rounded(.up)), end = Int(right.min().rounded(.down))
        solid = start ..< max(start, end)
    }

    @inline(__always)
    func coverage(_ x: Int) -> Float {
        if solid.contains(x) { return 1 }
        let start = Float(x)
        let overlap = pointwiseMin(right, SIMD8(repeating: start + 1)) - pointwiseMax(left, SIMD8(repeating: start))
        return pointwiseMax(overlap, SIMD8()).sum() / 8
    }
}

private struct GlyphAlphaSource {
    let width: Int
    let height: Int
    let rowBlocks: Int
    let transposed8: [SIMD8<Float>]
    let nonZeroRows: Range<Int>
    let nonZeroCols: Range<Int>

    init(_ glyph: UniqueGiftGlyphMask) {
        width = glyph.width
        height = glyph.height
        let blocks = (height + 7) >> 3
        rowBlocks = blocks
        var t = [SIMD8<Float>](repeating: .zero, count: width * blocks)
        var firstY = height, lastY = -1, firstX = width, lastX = -1
        for y in 0 ..< height {
            let row = y * width, yb = y >> 3, lane = y & 7
            for x in 0 ..< width {
                let v = glyph.alpha[row + x]
                if v != 0 {
                    t[x * blocks + yb][lane] = Float(v)
                    if y < firstY { firstY = y }
                    if y > lastY { lastY = y }
                    if x < firstX { firstX = x }
                    if x > lastX { lastX = x }
                }
            }
        }
        transposed8 = t
        nonZeroRows = firstY <= lastY ? firstY ..< (lastY + 1) : 0 ..< 0
        nonZeroCols = firstX <= lastX ? firstX ..< (lastX + 1) : 0 ..< 0
    }
}

private struct RasterPaint {
    private static let steps = 1024
    private static let conversions = 16
    private static let symLimit: Float = 4_194_304
    private static let one4 = SIMD4<Float>(repeating: 1)
    private static let half4 = SIMD4<Float>(repeating: 0.5)
    private static let steps4 = SIMD4<Float>(repeating: 1024)
    private static let step4 = SIMD4<Float>(repeating: 4)
    private static let offsets4 = SIMD4<Float>(0.5, 1.5, 2.5, 3.5)
    private static let one8 = SIMD8<Float>(repeating: 1)
    private static let half8 = SIMD8<Float>(repeating: 0.5)
    private static let steps8 = SIMD8<Float>(repeating: 1024)
    private static let step8 = SIMD8<Float>(repeating: 8)
    private static let offsets8 = SIMD8<Float>(0.5, 1.5, 2.5, 3.5, 4.5, 5.5, 6.5, 7.5)

    let rows: Range<Int>
    let isSolidFill: Bool
    let isOpaqueGradient: Bool
    let hasGlyphs: Bool
    var verticalMirrorSum: Int? { symSumY }
    private let isEdgeTransparent: Bool
    private let columns: Range<Int>
    private let clip: CGRect
    private let clipInside: Range<Int>
    private let ramp: [SIMD4<Float>]
    private let packed: [UInt32]
    private let center: SIMD2<Float>
    private let slope: SIMD2<Float>
    private let symSumX: Int?
    private let symSumY: Int?
    private let glyphs: [PlacedGlyph]?
    private let rowBuckets: [[Int]]
    private let rowDisjoint: [Bool]

    private init(ramp: [SIMD4<Float>], clip: CGRect, center: SIMD2<Float>, slope: SIMD2<Float>, glyphs: [PlacedGlyph]?, isOpaque: Bool, canvas: RasterCanvas) {
        (self.ramp, self.clip, self.center, self.slope, self.glyphs) = (ramp, clip, center, slope, glyphs)
        isSolidFill = slope == SIMD2() && glyphs == nil
        isOpaqueGradient = isOpaque && glyphs == nil
        hasGlyphs = glyphs != nil
        isEdgeTransparent = ramp.last == SIMD4<Float>.zero
        packed = ramp.map(Self.pack)
        columns = PixelSpan.covering(clip.left, clip.right, limit: canvas.width)
        clipInside = PixelSpan.inside(clip.left, clip.right, columns)
        rows = PixelSpan.covering(clip.top, clip.bottom, limit: canvas.height)
        let twoX = center.x * 2
        symSumX = abs(center.x) < Self.symLimit && twoX == twoX.rounded() && canvas.width < Int(Self.symLimit) ? Int(twoX) - 1 : nil
        let twoY = center.y * 2
        symSumY = abs(center.y) < Self.symLimit && twoY == twoY.rounded() && canvas.height < Int(Self.symLimit) ? Int(twoY) - 1 : nil
        if let glyphs = glyphs, !rows.isEmpty {
            var buckets = [[Int]](repeating: [], count: rows.count)
            for (gi, glyph) in glyphs.enumerated() where glyph.hasSamples {
                let lo = max(rows.lowerBound, glyph.pixelRows.lowerBound)
                let hi = min(rows.upperBound, glyph.pixelRows.upperBound)
                if lo < hi {
                    for r in lo ..< hi { buckets[r - rows.lowerBound].append(gi) }
                }
            }
            var disjoint = [Bool](repeating: true, count: rows.count)
            for idx in 0 ..< buckets.count where buckets[idx].count > 1 {
                let b = buckets[idx]
                outer: for i in 0 ..< b.count {
                    let a = glyphs[b[i]].columns
                    for j in (i + 1) ..< b.count {
                        let c = glyphs[b[j]].columns
                        if a.lowerBound < c.upperBound && c.lowerBound < a.upperBound {
                            disjoint[idx] = false
                            break outer
                        }
                    }
                }
            }
            rowBuckets = buckets
            rowDisjoint = disjoint
        } else {
            rowBuckets = []
            rowDisjoint = []
        }
    }

    init(fill: UInt32, bounds: CGRect, canvas: RasterCanvas, convert: UniqueGiftBackgroundRenderer.ColorConversion) {
        let color = SIMD4<Float>(SIMD4(convert(UniqueGiftBackgroundRenderer.components(fill)), 1) * 255)
        self.init(ramp: [color], clip: canvas.scaled(bounds), center: SIMD2(), slope: SIMD2(), glyphs: nil, isOpaque: true, canvas: canvas)
    }

    init(_ layer: UniqueGiftGradientLayer, glyph: GlyphAlphaSource?, canvas: RasterCanvas, convert: UniqueGiftBackgroundRenderer.ColorConversion) {
        let ellipse = canvas.scaled(CGRect(origin: layer.ellipse.center, size: layer.ellipse.radii))
        let clipRect = canvas.scaled(layer.clip)
        let clipCols = PixelSpan.covering(clipRect.left, clipRect.right, limit: canvas.width)
        let clipRows = PixelSpan.covering(clipRect.top, clipRect.bottom, limit: canvas.height)
        let builtRamp = Self.ramp(layer.stops, convert: convert)
        let edgeZero = builtRamp.last == SIMD4<Float>.zero
        let c = SIMD2(Float(ellipse.left), Float(ellipse.top))
        let s = SIMD2(1 / Float(ellipse.size.width), 1 / Float(ellipse.size.height))
        let glyphs = layer.glyphMask.map { items in
            glyph.map { glyph -> [PlacedGlyph] in
                guard !glyph.nonZeroRows.isEmpty else { return [] }
                var list: [PlacedGlyph] = []
                list.reserveCapacity(items.count)
                var weightScratch: [CGFloat] = []
                for item in items {
                    let frame = canvas.scaled(item.frame)
                    if edgeZero && s != SIMD2() {
                        let loX = Float(frame.left.rounded(.down)), hiX = Float(frame.right.rounded(.up))
                        let loY = Float(frame.top.rounded(.down)), hiY = Float(frame.bottom.rounded(.up))
                        let nx = min(max(c.x, loX), hiX), ny = min(max(c.y, loY), hiY)
                        let dx = (nx - c.x) * s.x, dy = (ny - c.y) * s.y
                        if dx * dx + dy * dy >= 1 { continue }
                    }
                    let placed = PlacedGlyph(glyph, frame: frame, alpha: item.alpha, clipCols: clipCols, clipRows: clipRows, canvas: canvas, scratch: &weightScratch)
                    if placed.hasSamples { list.append(placed) }
                }
                return list
            } ?? []
        }
        let isOpaque = layer.stops.first?.alpha == 1.0 && layer.stops.last?.alpha == 1.0
        self.init(ramp: builtRamp, clip: clipRect, center: c, slope: s, glyphs: glyphs, isOpaque: isOpaque, canvas: canvas)
    }

    @inline(__always)
    func opaqueInner(row: Int, shape: RoundedRow) -> Range<Int> {
        guard isOpaqueGradient, rows.contains(row), PixelSpan.coverage(row, clip.top, clip.bottom) >= 1 else { return 0 ..< 0 }
        return shape.solid.clamped(to: clipInside)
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

    @inline(__always)
    private static func pack(_ color: SIMD4<Float>) -> UInt32 {
        UInt32(color.w + 0.5) << 24 | UInt32(color.x + 0.5) << 16 | UInt32(color.y + 0.5) << 8 | UInt32(color.z + 0.5)
    }

    @inline(__always)
    private static func unpack(_ pixel: UInt32) -> SIMD4<Float> {
        SIMD4(Float((pixel >> 16) & 0xff), Float((pixel >> 8) & 0xff), Float(pixel & 0xff), Float(pixel >> 24))
    }

    @inline(__always)
    static func stepsFor(_ xf: SIMD8<Float>, centerX: SIMD8<Float>, slopeX: SIMD8<Float>, sq: SIMD8<Float>) -> SIMD8<Float> {
        let dx = (xf - centerX) * slopeX
        return pointwiseMin(one8, (dx * dx + sq).squareRoot()) * steps8 + half8
    }

    @inline(__always)
    static func stepsFor4(_ xf: SIMD4<Float>, centerX: SIMD4<Float>, slopeX: SIMD4<Float>, sq: SIMD4<Float>) -> SIMD4<Float> {
        let dx = (xf - centerX) * slopeX
        return pointwiseMin(one4, (dx * dx + sq).squareRoot()) * steps4 + half4
    }

    @inline(__always)
    private func stepIndex(_ x: Int, square: Float) -> Int {
        let dx = (Float(x) + 0.5 - center.x) * slope.x
        return Int(min(1, (dx * dx + square).squareRoot()) * Float(Self.steps) + 0.5)
    }

    @inline(__always)
    static func blendSample(_ existing: UInt32, sample: SIMD4<Float>, coverage: Float) -> UInt32 {
        let color = sample * coverage
        return Self.pack(color + Self.unpack(existing) * (1 - color.w / 255))
    }

    @inline(__always)
    private func blendPixel(_ existing: UInt32, x: Int, coverage: Float, isSolid: Bool, square: Float) -> UInt32 {
        Self.blendSample(existing, sample: isSolid ? ramp[0] : ramp[stepIndex(x, square: square)], coverage: coverage)
    }

    @inline(__always)
    private func ellipseRange(within range: Range<Int>, square: Float) -> Range<Int> {
        let halfSpan = (1 - square).squareRoot() / abs(slope.x)
        let lo = max(range.lowerBound, min(range.upperBound, Int((center.x - halfSpan - 0.5).rounded(.down))))
        let hi = max(lo, min(range.upperBound, Int((center.x + halfSpan - 0.5).rounded(.up)) + 1))
        return lo ..< hi
    }

    @inline(__always)
    private func fillGlyphMask(row: Int, limit: Range<Int>, glyphs: [PlacedGlyph], mask: inout [Float]) -> Range<Int> {
        let indices = rowBuckets[row - rows.lowerBound]
        guard !indices.isEmpty, !limit.isEmpty else { return 0 ..< 0 }
        var clearMin = mask.count, clearMax = 0
        for gi in indices {
            let cols = glyphs[gi].columns
            if cols.upperBound <= limit.lowerBound || cols.lowerBound >= limit.upperBound { continue }
            if cols.lowerBound < clearMin { clearMin = cols.lowerBound }
            if cols.upperBound > clearMax { clearMax = cols.upperBound }
        }
        guard clearMin < clearMax else { return 0 ..< 0 }
        let activeLo = max(limit.lowerBound, clearMin), activeHi = min(limit.upperBound, clearMax)
        guard activeLo < activeHi else { return 0 ..< 0 }
        for x in clearMin ..< clearMax { mask[x] = 0 }
        for gi in indices {
            let cols = glyphs[gi].columns
            if cols.upperBound <= limit.lowerBound || cols.lowerBound >= limit.upperBound { continue }
            glyphs[gi].screen(onto: &mask, row: row)
        }
        return activeLo ..< activeHi
    }

    #if compiler(>=6.4) && _endian(little)
    @available(macOS 26.0, *)
    private func fillGradientRange(into words: inout MutableSpan<UInt32>, rowStart: Int, range: Range<Int>, square: Float, packedSpan: Span<UInt32>) {
        let cx = SIMD8<Float>(repeating: center.x), sx = SIMD8<Float>(repeating: slope.x), sq = SIMD8<Float>(repeating: square)
        var x = range.lowerBound, xf = SIMD8<Float>(repeating: Float(x)) + Self.offsets8
        while x + 8 <= range.upperBound {
            let t = Self.stepsFor(xf, centerX: cx, slopeX: sx, sq: sq)
            let d = rowStart + x
            words[d] = packedSpan[Int(t[0])]; words[d + 1] = packedSpan[Int(t[1])]
            words[d + 2] = packedSpan[Int(t[2])]; words[d + 3] = packedSpan[Int(t[3])]
            words[d + 4] = packedSpan[Int(t[4])]; words[d + 5] = packedSpan[Int(t[5])]
            words[d + 6] = packedSpan[Int(t[6])]; words[d + 7] = packedSpan[Int(t[7])]
            x += 8; xf += Self.step8
        }
        while x < range.upperBound {
            words[rowStart + x] = packedSpan[stepIndex(x, square: square)]
            x += 1
        }
    }

    @available(macOS 26.0, *)
    private func fillGradientMirrored(into words: inout MutableSpan<UInt32>, rowStart: Int, range: Range<Int>, sumX: Int, square: Float, packedSpan: Span<UInt32>) {
        let mirLo = max(range.lowerBound, sumX + 1 - range.upperBound)
        let mirHi = min(range.upperBound, (sumX + 1) >> 1)
        if mirLo >= mirHi {
            fillGradientRange(into: &words, rowStart: rowStart, range: range, square: square, packedSpan: packedSpan)
            return
        }
        if range.lowerBound < mirLo { fillGradientRange(into: &words, rowStart: rowStart, range: range.lowerBound ..< mirLo, square: square, packedSpan: packedSpan) }
        let cx = SIMD8<Float>(repeating: center.x), sx = SIMD8<Float>(repeating: slope.x), sq = SIMD8<Float>(repeating: square)
        var x = mirLo, xf = SIMD8<Float>(repeating: Float(x)) + Self.offsets8
        while x + 8 <= mirHi {
            let t = Self.stepsFor(xf, centerX: cx, slopeX: sx, sq: sq)
            let d = rowStart + x, m = rowStart + sumX - x
            let p0 = packedSpan[Int(t[0])], p1 = packedSpan[Int(t[1])], p2 = packedSpan[Int(t[2])], p3 = packedSpan[Int(t[3])]
            let p4 = packedSpan[Int(t[4])], p5 = packedSpan[Int(t[5])], p6 = packedSpan[Int(t[6])], p7 = packedSpan[Int(t[7])]
            words[d] = p0; words[m] = p0; words[d + 1] = p1; words[m - 1] = p1
            words[d + 2] = p2; words[m - 2] = p2; words[d + 3] = p3; words[m - 3] = p3
            words[d + 4] = p4; words[m - 4] = p4; words[d + 5] = p5; words[m - 5] = p5
            words[d + 6] = p6; words[m - 6] = p6; words[d + 7] = p7; words[m - 7] = p7
            x += 8; xf += Self.step8
        }
        while x < mirHi {
            let p = packedSpan[stepIndex(x, square: square)]
            words[rowStart + x] = p; words[rowStart + sumX - x] = p
            x += 1
        }
        let midEnd = sumX + 1 - mirHi
        if mirHi < midEnd { fillGradientRange(into: &words, rowStart: rowStart, range: mirHi ..< midEnd, square: square, packedSpan: packedSpan) }
        let rightStart = sumX + 1 - mirLo
        if rightStart < range.upperBound { fillGradientRange(into: &words, rowStart: rowStart, range: rightStart ..< range.upperBound, square: square, packedSpan: packedSpan) }
    }

    @available(macOS 26.0, *)
    private func blendMaskedRange(into words: inout MutableSpan<UInt32>, rowStart: Int, active: Range<Int>, inner: Range<Int>, vertical: Float, isSolid: Bool, square: Float, shape: RoundedRow, maskSpan: Span<Float>, rampSpan: Span<SIMD4<Float>>) {
        for x in active.lowerBound ..< inner.lowerBound {
            let m = maskSpan[x]
            if m > 0 { words[rowStart + x] = blendPixel(words[rowStart + x], x: x, coverage: m * vertical * shape.coverage(x) * PixelSpan.coverage(x, clip.left, clip.right), isSolid: isSolid, square: square) }
        }
        if isSolid || square >= 1 {
            let sample = isSolid ? rampSpan[0] : rampSpan[Self.steps]
            if sample != .zero {
                for x in inner {
                    let m = maskSpan[x]
                    if m > 0 { words[rowStart + x] = Self.blendSample(words[rowStart + x], sample: sample, coverage: m) }
                }
            }
        } else {
            let cx = SIMD4<Float>(repeating: center.x), sx = SIMD4<Float>(repeating: slope.x), sq = SIMD4<Float>(repeating: square)
            var x = inner.lowerBound, xf = SIMD4<Float>(repeating: Float(x)) + Self.offsets4
            while x + 4 <= inner.upperBound {
                let m0 = maskSpan[x], m1 = maskSpan[x + 1], m2 = maskSpan[x + 2], m3 = maskSpan[x + 3]
                if m0 > 0 || m1 > 0 || m2 > 0 || m3 > 0 {
                    let t = Self.stepsFor4(xf, centerX: cx, slopeX: sx, sq: sq)
                    let d = rowStart + x
                    if m0 > 0 { words[d] = Self.blendSample(words[d], sample: rampSpan[Int(t[0])], coverage: m0) }
                    if m1 > 0 { words[d + 1] = Self.blendSample(words[d + 1], sample: rampSpan[Int(t[1])], coverage: m1) }
                    if m2 > 0 { words[d + 2] = Self.blendSample(words[d + 2], sample: rampSpan[Int(t[2])], coverage: m2) }
                    if m3 > 0 { words[d + 3] = Self.blendSample(words[d + 3], sample: rampSpan[Int(t[3])], coverage: m3) }
                }
                x += 4; xf += Self.step4
            }
            while x < inner.upperBound {
                let m = maskSpan[x]
                if m > 0 { words[rowStart + x] = Self.blendSample(words[rowStart + x], sample: rampSpan[stepIndex(x, square: square)], coverage: m) }
                x += 1
            }
        }
        for x in inner.upperBound ..< active.upperBound {
            let m = maskSpan[x]
            if m > 0 { words[rowStart + x] = blendPixel(words[rowStart + x], x: x, coverage: m * vertical * shape.coverage(x) * PixelSpan.coverage(x, clip.left, clip.right), isSolid: isSolid, square: square) }
        }
    }

    @available(macOS 26.0, *)
    func blend(into words: inout MutableSpan<UInt32>, rowStart: Int, row: Int, rowWords: Int, shape: RoundedRow, skipInner: Range<Int>, opaqueSpans: [Range<Int>]?, mask: inout [Float]) {
        let vertical = PixelSpan.coverage(row, clip.top, clip.bottom)
        let isSolid = slope == SIMD2()
        let dy = isSolid ? 0 : (Float(row) + 0.5 - center.y) * slope.y
        let square = dy * dy
        if let glyphs = glyphs {
            if !isSolid && isEdgeTransparent && square >= 1 { return }
            let bucketIdx = row - rows.lowerBound
            let indices = rowBuckets[bucketIdx]
            guard !indices.isEmpty else { return }
            let colLimit = (!isSolid && isEdgeTransparent) ? ellipseRange(within: columns, square: square) : columns
            guard !colLimit.isEmpty else { return }
            let rampSpan = ramp.span
            if rowDisjoint[bucketIdx] {
                let rowInner = vertical < 1 ? (0 ..< 0) : shape.solid.clamped(to: clipInside).clamped(to: colLimit)
                for gi in indices {
                    let cols = glyphs[gi].columns
                    if cols.upperBound <= colLimit.lowerBound || cols.lowerBound >= colLimit.upperBound { continue }
                    if !isSolid && square < 1 && cols.lowerBound >= rowInner.lowerBound && cols.upperBound <= rowInner.upperBound {
                        glyphs[gi].blendDirectGradient(into: &words, rowStart: rowStart, row: row, centerX: center.x, slopeX: slope.x, square: square, rampSpan: rampSpan)
                    } else {
                        for x in cols { mask[x] = 0 }
                        glyphs[gi].screen(onto: &mask, row: row)
                        let active = cols.clamped(to: colLimit)
                        let inner = vertical < 1 ? active.lowerBound ..< active.lowerBound : shape.solid.clamped(to: clipInside).clamped(to: active)
                        blendMaskedRange(into: &words, rowStart: rowStart, active: active, inner: inner, vertical: vertical, isSolid: isSolid, square: square, shape: shape, maskSpan: mask.span, rampSpan: rampSpan)
                    }
                }
                return
            }
            let active = fillGlyphMask(row: row, limit: colLimit, glyphs: glyphs, mask: &mask)
            guard !active.isEmpty else { return }
            let inner = vertical < 1 ? active.lowerBound ..< active.lowerBound : shape.solid.clamped(to: clipInside).clamped(to: active)
            blendMaskedRange(into: &words, rowStart: rowStart, active: active, inner: inner, vertical: vertical, isSolid: isSolid, square: square, shape: shape, maskSpan: mask.span, rampSpan: rampSpan)
            return
        }
        let inner = vertical < 1 ? columns.lowerBound ..< columns.lowerBound : shape.solid.clamped(to: clipInside)
        for x in columns.lowerBound ..< inner.lowerBound {
            words[rowStart + x] = blendPixel(words[rowStart + x], x: x, coverage: vertical * shape.coverage(x) * PixelSpan.coverage(x, clip.left, clip.right), isSolid: isSolid, square: square)
        }
        if isSolid {
            let fill = packed[0], skip = skipInner.clamped(to: inner)
            for x in inner.lowerBound ..< skip.lowerBound { words[rowStart + x] = fill }
            for x in skip.upperBound ..< inner.upperBound { words[rowStart + x] = fill }
        } else if square >= 1 {
            let edge = packed[Self.steps]
            for x in inner { words[rowStart + x] = edge }
        } else {
            var copied = false
            if let sumY = symSumY, let spans = opaqueSpans {
                let mr = sumY - row
                if mr >= 0 && mr < row {
                    let prev = spans[mr]
                    if prev.lowerBound <= inner.lowerBound && prev.upperBound >= inner.upperBound {
                        let srcRow = mr * rowWords
                        for x in inner { words[rowStart + x] = words[srcRow + x] }
                        copied = true
                    }
                }
            }
            if !copied {
                let packedSpan = packed.span, edge = packedSpan[Self.steps]
                let ell = ellipseRange(within: inner, square: square)
                for x in inner.lowerBound ..< ell.lowerBound { words[rowStart + x] = edge }
                if let sumX = symSumX {
                    fillGradientMirrored(into: &words, rowStart: rowStart, range: ell, sumX: sumX, square: square, packedSpan: packedSpan)
                } else {
                    fillGradientRange(into: &words, rowStart: rowStart, range: ell, square: square, packedSpan: packedSpan)
                }
                for x in ell.upperBound ..< inner.upperBound { words[rowStart + x] = edge }
            }
        }
        for x in inner.upperBound ..< columns.upperBound {
            words[rowStart + x] = blendPixel(words[rowStart + x], x: x, coverage: vertical * shape.coverage(x) * PixelSpan.coverage(x, clip.left, clip.right), isSolid: isSolid, square: square)
        }
    }
    #endif

    private func fillGradientLine(into line: inout [UInt32], range: Range<Int>, square: Float) {
        let cx = SIMD8<Float>(repeating: center.x), sx = SIMD8<Float>(repeating: slope.x), sq = SIMD8<Float>(repeating: square)
        var x = range.lowerBound, xf = SIMD8<Float>(repeating: Float(x)) + Self.offsets8
        while x + 8 <= range.upperBound {
            let t = Self.stepsFor(xf, centerX: cx, slopeX: sx, sq: sq)
            line[x] = packed[Int(t[0])]; line[x + 1] = packed[Int(t[1])]
            line[x + 2] = packed[Int(t[2])]; line[x + 3] = packed[Int(t[3])]
            line[x + 4] = packed[Int(t[4])]; line[x + 5] = packed[Int(t[5])]
            line[x + 6] = packed[Int(t[6])]; line[x + 7] = packed[Int(t[7])]
            x += 8; xf += Self.step8
        }
        while x < range.upperBound {
            line[x] = packed[stepIndex(x, square: square)]
            x += 1
        }
    }

    private func fillGradientMirroredLine(into line: inout [UInt32], range: Range<Int>, sumX: Int, square: Float) {
        let mirLo = max(range.lowerBound, sumX + 1 - range.upperBound)
        let mirHi = min(range.upperBound, (sumX + 1) >> 1)
        if mirLo >= mirHi { fillGradientLine(into: &line, range: range, square: square); return }
        if range.lowerBound < mirLo { fillGradientLine(into: &line, range: range.lowerBound ..< mirLo, square: square) }
        let cx = SIMD8<Float>(repeating: center.x), sx = SIMD8<Float>(repeating: slope.x), sq = SIMD8<Float>(repeating: square)
        var x = mirLo, xf = SIMD8<Float>(repeating: Float(x)) + Self.offsets8
        while x + 8 <= mirHi {
            let t = Self.stepsFor(xf, centerX: cx, slopeX: sx, sq: sq), m = sumX - x
            let p0 = packed[Int(t[0])], p1 = packed[Int(t[1])], p2 = packed[Int(t[2])], p3 = packed[Int(t[3])]
            let p4 = packed[Int(t[4])], p5 = packed[Int(t[5])], p6 = packed[Int(t[6])], p7 = packed[Int(t[7])]
            line[x] = p0; line[m] = p0; line[x + 1] = p1; line[m - 1] = p1
            line[x + 2] = p2; line[m - 2] = p2; line[x + 3] = p3; line[m - 3] = p3
            line[x + 4] = p4; line[m - 4] = p4; line[x + 5] = p5; line[m - 5] = p5
            line[x + 6] = p6; line[m - 6] = p6; line[x + 7] = p7; line[m - 7] = p7
            x += 8; xf += Self.step8
        }
        while x < mirHi {
            let p = packed[stepIndex(x, square: square)]
            line[x] = p; line[sumX - x] = p
            x += 1
        }
        let midEnd = sumX + 1 - mirHi
        if mirHi < midEnd { fillGradientLine(into: &line, range: mirHi ..< midEnd, square: square) }
        let rightStart = sumX + 1 - mirLo
        if rightStart < range.upperBound { fillGradientLine(into: &line, range: rightStart ..< range.upperBound, square: square) }
    }

    private func blendMaskedRangeLine(into line: inout [UInt32], active: Range<Int>, inner: Range<Int>, vertical: Float, isSolid: Bool, square: Float, shape: RoundedRow, mask: [Float]) {
        for x in active.lowerBound ..< inner.lowerBound {
            let m = mask[x]
            if m > 0 { line[x] = blendPixel(line[x], x: x, coverage: m * vertical * shape.coverage(x) * PixelSpan.coverage(x, clip.left, clip.right), isSolid: isSolid, square: square) }
        }
        if isSolid || square >= 1 {
            let sample = isSolid ? ramp[0] : ramp[Self.steps]
            if sample != .zero {
                for x in inner {
                    let m = mask[x]
                    if m > 0 { line[x] = Self.blendSample(line[x], sample: sample, coverage: m) }
                }
            }
        } else {
            let cx = SIMD4<Float>(repeating: center.x), sx = SIMD4<Float>(repeating: slope.x), sq = SIMD4<Float>(repeating: square)
            var x = inner.lowerBound, xf = SIMD4<Float>(repeating: Float(x)) + Self.offsets4
            while x + 4 <= inner.upperBound {
                let m0 = mask[x], m1 = mask[x + 1], m2 = mask[x + 2], m3 = mask[x + 3]
                if m0 > 0 || m1 > 0 || m2 > 0 || m3 > 0 {
                    let t = Self.stepsFor4(xf, centerX: cx, slopeX: sx, sq: sq)
                    if m0 > 0 { line[x] = Self.blendSample(line[x], sample: ramp[Int(t[0])], coverage: m0) }
                    if m1 > 0 { line[x + 1] = Self.blendSample(line[x + 1], sample: ramp[Int(t[1])], coverage: m1) }
                    if m2 > 0 { line[x + 2] = Self.blendSample(line[x + 2], sample: ramp[Int(t[2])], coverage: m2) }
                    if m3 > 0 { line[x + 3] = Self.blendSample(line[x + 3], sample: ramp[Int(t[3])], coverage: m3) }
                }
                x += 4; xf += Self.step4
            }
            while x < inner.upperBound {
                let m = mask[x]
                if m > 0 { line[x] = Self.blendSample(line[x], sample: ramp[stepIndex(x, square: square)], coverage: m) }
                x += 1
            }
        }
        for x in inner.upperBound ..< active.upperBound {
            let m = mask[x]
            if m > 0 { line[x] = blendPixel(line[x], x: x, coverage: m * vertical * shape.coverage(x) * PixelSpan.coverage(x, clip.left, clip.right), isSolid: isSolid, square: square) }
        }
    }

    func blend(into line: inout [UInt32], row: Int, shape: RoundedRow, skipInner: Range<Int>, mask: inout [Float]) {
        let vertical = PixelSpan.coverage(row, clip.top, clip.bottom)
        let isSolid = slope == SIMD2()
        let dy = isSolid ? 0 : (Float(row) + 0.5 - center.y) * slope.y
        let square = dy * dy
        if let glyphs = glyphs {
            if !isSolid && isEdgeTransparent && square >= 1 { return }
            let bucketIdx = row - rows.lowerBound
            let indices = rowBuckets[bucketIdx]
            guard !indices.isEmpty else { return }
            let colLimit = (!isSolid && isEdgeTransparent) ? ellipseRange(within: columns, square: square) : columns
            guard !colLimit.isEmpty else { return }
            if rowDisjoint[bucketIdx] {
                let rowInner = vertical < 1 ? (0 ..< 0) : shape.solid.clamped(to: clipInside).clamped(to: colLimit)
                for gi in indices {
                    let cols = glyphs[gi].columns
                    if cols.upperBound <= colLimit.lowerBound || cols.lowerBound >= colLimit.upperBound { continue }
                    if !isSolid && square < 1 && cols.lowerBound >= rowInner.lowerBound && cols.upperBound <= rowInner.upperBound {
                        glyphs[gi].blendDirectGradientLine(into: &line, row: row, centerX: center.x, slopeX: slope.x, square: square, ramp: ramp)
                    } else {
                        for x in cols { mask[x] = 0 }
                        glyphs[gi].screen(onto: &mask, row: row)
                        let active = cols.clamped(to: colLimit)
                        let inner = vertical < 1 ? active.lowerBound ..< active.lowerBound : shape.solid.clamped(to: clipInside).clamped(to: active)
                        blendMaskedRangeLine(into: &line, active: active, inner: inner, vertical: vertical, isSolid: isSolid, square: square, shape: shape, mask: mask)
                    }
                }
                return
            }
            let active = fillGlyphMask(row: row, limit: colLimit, glyphs: glyphs, mask: &mask)
            guard !active.isEmpty else { return }
            let inner = vertical < 1 ? active.lowerBound ..< active.lowerBound : shape.solid.clamped(to: clipInside).clamped(to: active)
            blendMaskedRangeLine(into: &line, active: active, inner: inner, vertical: vertical, isSolid: isSolid, square: square, shape: shape, mask: mask)
            return
        }
        let inner = vertical < 1 ? columns.lowerBound ..< columns.lowerBound : shape.solid.clamped(to: clipInside)
        for x in columns.lowerBound ..< inner.lowerBound {
            line[x] = blendPixel(line[x], x: x, coverage: vertical * shape.coverage(x) * PixelSpan.coverage(x, clip.left, clip.right), isSolid: isSolid, square: square)
        }
        if isSolid {
            let fill = packed[0], skip = skipInner.clamped(to: inner)
            for x in inner.lowerBound ..< skip.lowerBound { line[x] = fill }
            for x in skip.upperBound ..< inner.upperBound { line[x] = fill }
        } else if square >= 1 {
            let edge = packed[Self.steps]
            for x in inner { line[x] = edge }
        } else {
            let edge = packed[Self.steps], ell = ellipseRange(within: inner, square: square)
            for x in inner.lowerBound ..< ell.lowerBound { line[x] = edge }
            if let sumX = symSumX {
                fillGradientMirroredLine(into: &line, range: ell, sumX: sumX, square: square)
            } else {
                fillGradientLine(into: &line, range: ell, square: square)
            }
            for x in ell.upperBound ..< inner.upperBound { line[x] = edge }
        }
        for x in inner.upperBound ..< columns.upperBound {
            line[x] = blendPixel(line[x], x: x, coverage: vertical * shape.coverage(x) * PixelSpan.coverage(x, clip.left, clip.right), isSolid: isSolid, square: square)
        }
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
    private static let gradientSteps: Float = 1024
    private static let step4 = SIMD4<Float>(repeating: 4)
    private static let offsets4 = SIMD4<Float>(0.5, 1.5, 2.5, 3.5)
    private let alpha: Float
    let columns: Range<Int>
    private let rows: GlyphResampling
    private let firstRow: Int
    private let colBlocks: Int
    private let samples4: [SIMD4<Float>]

    var hasSamples: Bool { !samples4.isEmpty }
    var pixelRows: Range<Int> { rows.pixels }

    init(_ glyph: GlyphAlphaSource, frame: CGRect, alpha: CGFloat, clipCols: Range<Int>, clipRows: Range<Int>, canvas: RasterCanvas, scratch: inout [CGFloat]) {
        let horizontal = GlyphResampling(from: frame.left, length: frame.size.width, count: glyph.width, limit: canvas.width, clip: clipCols, scratch: &scratch)
        rows = GlyphResampling(from: frame.top, length: frame.size.height, count: glyph.height, limit: canvas.height, clip: clipRows, scratch: &scratch)
        columns = horizontal.pixels
        self.alpha = Float(alpha)
        guard !rows.pixels.isEmpty, !columns.isEmpty, !glyph.nonZeroRows.isEmpty else {
            (firstRow, colBlocks, samples4) = (0, 0, [])
            return
        }
        var minRow = glyph.height, maxRow = -1
        for tap in rows.taps where tap.count > 0 {
            let end = tap.start + tap.count - 1
            if tap.start < minRow { minRow = tap.start }
            if end > maxRow { maxRow = end }
        }
        guard minRow <= maxRow else {
            (firstRow, colBlocks, samples4) = (0, 0, [])
            return
        }
        let baseBlock = minRow >> 3, endBlock = (maxRow >> 3) + 1, alignedFirst = baseBlock << 3
        firstRow = alignedFirst
        let columnCount = columns.count, blocks = (columnCount + 3) >> 2
        colBlocks = blocks
        var built = [SIMD4<Float>](repeating: .zero, count: ((endBlock - baseBlock) << 3) * blocks)
        let yLo = max(minRow, glyph.nonZeroRows.lowerBound), yHi = min(maxRow + 1, glyph.nonZeroRows.upperBound)
        if yLo < yHi {
            Self.resampleHorizontal(
                columnCount: columnCount, blocks: blocks, alignedFirst: alignedFirst,
                yBlockLo: yLo >> 3, yBlockHi: (yHi + 7) >> 3,
                colLo: glyph.nonZeroCols.lowerBound, colHi: glyph.nonZeroCols.upperBound,
                rowBlocks: glyph.rowBlocks, alphaT8: glyph.transposed8,
                hTaps: horizontal.taps, hWeights: horizontal.weights, into: &built
            )
        }
        samples4 = built
    }

    @inline(__always)
    private static func resampleColumn(_ tap: ResampleTap, active: Bool, yb: Int, rowBlocks: Int, alphaT8: [SIMD8<Float>], hWeights: [Float], inv255: SIMD8<Float>) -> SIMD8<Float> {
        guard active else { return .zero }
        var sum = SIMD8<Float>.zero
        for k in 0 ..< tap.count { sum += alphaT8[(tap.start + k) * rowBlocks + yb] * hWeights[tap.offset + k] }
        return sum / inv255
    }

    private static func resampleHorizontal(columnCount: Int, blocks: Int, alignedFirst: Int, yBlockLo: Int, yBlockHi: Int, colLo: Int, colHi: Int, rowBlocks: Int, alphaT8: [SIMD8<Float>], hTaps: [ResampleTap], hWeights: [Float], into built: inout [SIMD4<Float>]) {
        let emptyTap = ResampleTap(start: 0, offset: 0, count: 0)
        let inv255 = SIMD8<Float>(repeating: 255)
        for cb in 0 ..< blocks {
            let c0 = cb << 2
            let t0 = hTaps[c0]
            let t1 = c0 + 1 < columnCount ? hTaps[c0 + 1] : emptyTap
            let t2 = c0 + 2 < columnCount ? hTaps[c0 + 2] : emptyTap
            let t3 = c0 + 3 < columnCount ? hTaps[c0 + 3] : emptyTap
            let a0 = t0.count > 0 && t0.start < colHi && t0.start + t0.count > colLo
            let a1 = t1.count > 0 && t1.start < colHi && t1.start + t1.count > colLo
            let a2 = t2.count > 0 && t2.start < colHi && t2.start + t2.count > colLo
            let a3 = t3.count > 0 && t3.start < colHi && t3.start + t3.count > colLo
            if !a0 && !a1 && !a2 && !a3 { continue }
            for yb in yBlockLo ..< yBlockHi {
                let s0 = resampleColumn(t0, active: a0, yb: yb, rowBlocks: rowBlocks, alphaT8: alphaT8, hWeights: hWeights, inv255: inv255)
                let s1 = resampleColumn(t1, active: a1, yb: yb, rowBlocks: rowBlocks, alphaT8: alphaT8, hWeights: hWeights, inv255: inv255)
                let s2 = resampleColumn(t2, active: a2, yb: yb, rowBlocks: rowBlocks, alphaT8: alphaT8, hWeights: hWeights, inv255: inv255)
                let s3 = resampleColumn(t3, active: a3, yb: yb, rowBlocks: rowBlocks, alphaT8: alphaT8, hWeights: hWeights, inv255: inv255)
                let dst = ((yb << 3) - alignedFirst) * blocks + cb
                built[dst] = SIMD4(s0[0], s1[0], s2[0], s3[0])
                built[dst + blocks] = SIMD4(s0[1], s1[1], s2[1], s3[1])
                built[dst + blocks * 2] = SIMD4(s0[2], s1[2], s2[2], s3[2])
                built[dst + blocks * 3] = SIMD4(s0[3], s1[3], s2[3], s3[3])
                built[dst + blocks * 4] = SIMD4(s0[4], s1[4], s2[4], s3[4])
                built[dst + blocks * 5] = SIMD4(s0[5], s1[5], s2[5], s3[5])
                built[dst + blocks * 6] = SIMD4(s0[6], s1[6], s2[6], s3[6])
                built[dst + blocks * 7] = SIMD4(s0[7], s1[7], s2[7], s3[7])
            }
        }
    }

    #if compiler(>=6.4) && _endian(little)
    @available(macOS 26.0, *)
    func blendDirectGradient(into words: inout MutableSpan<UInt32>, rowStart: Int, row: Int, centerX: Float, slopeX: Float, square: Float, rampSpan: Span<SIMD4<Float>>) {
        let tap = rows.taps[row - rows.pixels.lowerBound]
        guard tap.count > 0 else { return }
        let columnCount = columns.count, blocks = colBlocks, fullBlocks = columnCount >> 2, tail = columnCount & 3
        let baseOffset = (tap.start - firstRow) * blocks, wStart = tap.offset, dstBase = columns.lowerBound
        let sSpan = samples4.span, wSpan = rows.weights.span
        let alpha4 = SIMD4<Float>(repeating: alpha), cx = SIMD4<Float>(repeating: centerX), sx = SIMD4<Float>(repeating: slopeX), sq = SIMD4<Float>(repeating: square)
        var xf = SIMD4<Float>(repeating: Float(dstBase)) + Self.offsets4
        for cb in 0 ..< fullBlocks {
            var sum4 = SIMD4<Float>.zero, rowOff = baseOffset + cb
            for k in 0 ..< tap.count { sum4 += sSpan[rowOff] * wSpan[wStart + k]; rowOff += blocks }
            let m = sum4 * alpha4
            if m[0] > 0 || m[1] > 0 || m[2] > 0 || m[3] > 0 {
                let t = RasterPaint.stepsFor4(xf, centerX: cx, slopeX: sx, sq: sq)
                let d = rowStart + dstBase + (cb << 2)
                if m[0] > 0 { words[d] = RasterPaint.blendSample(words[d], sample: rampSpan[Int(t[0])], coverage: m[0]) }
                if m[1] > 0 { words[d + 1] = RasterPaint.blendSample(words[d + 1], sample: rampSpan[Int(t[1])], coverage: m[1]) }
                if m[2] > 0 { words[d + 2] = RasterPaint.blendSample(words[d + 2], sample: rampSpan[Int(t[2])], coverage: m[2]) }
                if m[3] > 0 { words[d + 3] = RasterPaint.blendSample(words[d + 3], sample: rampSpan[Int(t[3])], coverage: m[3]) }
            }
            xf += Self.step4
        }
        if tail > 0 {
            var sum4 = SIMD4<Float>.zero, rowOff = baseOffset + fullBlocks
            for k in 0 ..< tap.count { sum4 += sSpan[rowOff] * wSpan[wStart + k]; rowOff += blocks }
            let m = sum4 * alpha4, xBase = dstBase + (fullBlocks << 2)
            for i in 0 ..< tail where m[i] > 0 {
                let dx = (Float(xBase + i) + 0.5 - centerX) * slopeX
                let step = Int(min(1, (dx * dx + square).squareRoot()) * Self.gradientSteps + 0.5)
                let d = rowStart + xBase + i
                words[d] = RasterPaint.blendSample(words[d], sample: rampSpan[step], coverage: m[i])
            }
        }
    }
    #endif

    func blendDirectGradientLine(into line: inout [UInt32], row: Int, centerX: Float, slopeX: Float, square: Float, ramp: [SIMD4<Float>]) {
        let tap = rows.taps[row - rows.pixels.lowerBound]
        guard tap.count > 0 else { return }
        let columnCount = columns.count, blocks = colBlocks, fullBlocks = columnCount >> 2, tail = columnCount & 3
        let baseOffset = (tap.start - firstRow) * blocks, wStart = tap.offset, dstBase = columns.lowerBound
        let vWeights = rows.weights
        let alpha4 = SIMD4<Float>(repeating: alpha), cx = SIMD4<Float>(repeating: centerX), sx = SIMD4<Float>(repeating: slopeX), sq = SIMD4<Float>(repeating: square)
        var xf = SIMD4<Float>(repeating: Float(dstBase)) + Self.offsets4
        for cb in 0 ..< fullBlocks {
            var sum4 = SIMD4<Float>.zero, rowOff = baseOffset + cb
            for k in 0 ..< tap.count { sum4 += samples4[rowOff] * vWeights[wStart + k]; rowOff += blocks }
            let m = sum4 * alpha4
            if m[0] > 0 || m[1] > 0 || m[2] > 0 || m[3] > 0 {
                let t = RasterPaint.stepsFor4(xf, centerX: cx, slopeX: sx, sq: sq)
                let x = dstBase + (cb << 2)
                if m[0] > 0 { line[x] = RasterPaint.blendSample(line[x], sample: ramp[Int(t[0])], coverage: m[0]) }
                if m[1] > 0 { line[x + 1] = RasterPaint.blendSample(line[x + 1], sample: ramp[Int(t[1])], coverage: m[1]) }
                if m[2] > 0 { line[x + 2] = RasterPaint.blendSample(line[x + 2], sample: ramp[Int(t[2])], coverage: m[2]) }
                if m[3] > 0 { line[x + 3] = RasterPaint.blendSample(line[x + 3], sample: ramp[Int(t[3])], coverage: m[3]) }
            }
            xf += Self.step4
        }
        if tail > 0 {
            var sum4 = SIMD4<Float>.zero, rowOff = baseOffset + fullBlocks
            for k in 0 ..< tap.count { sum4 += samples4[rowOff] * vWeights[wStart + k]; rowOff += blocks }
            let m = sum4 * alpha4, xBase = dstBase + (fullBlocks << 2)
            for i in 0 ..< tail where m[i] > 0 {
                let dx = (Float(xBase + i) + 0.5 - centerX) * slopeX
                let step = Int(min(1, (dx * dx + square).squareRoot()) * Self.gradientSteps + 0.5)
                line[xBase + i] = RasterPaint.blendSample(line[xBase + i], sample: ramp[step], coverage: m[i])
            }
        }
    }

    func screen(onto mask: inout [Float], row: Int) {
        let tap = rows.taps[row - rows.pixels.lowerBound]
        guard tap.count > 0 else { return }
        let columnCount = columns.count, blocks = colBlocks, fullBlocks = columnCount >> 2, tail = columnCount & 3
        let baseOffset = (tap.start - firstRow) * blocks, wStart = tap.offset, dstBase = columns.lowerBound
        let vWeights = rows.weights, alpha4 = SIMD4<Float>(repeating: alpha), one4 = SIMD4<Float>(repeating: 1)
        for cb in 0 ..< fullBlocks {
            var sum4 = SIMD4<Float>.zero, rowOff = baseOffset + cb
            for k in 0 ..< tap.count { sum4 += samples4[rowOff] * vWeights[wStart + k]; rowOff += blocks }
            let x = dstBase + (cb << 2)
            let cur = SIMD4(mask[x], mask[x + 1], mask[x + 2], mask[x + 3])
            let updated = cur + sum4 * alpha4 * (one4 - cur)
            mask[x] = updated[0]; mask[x + 1] = updated[1]; mask[x + 2] = updated[2]; mask[x + 3] = updated[3]
        }
        if tail > 0 {
            var sum4 = SIMD4<Float>.zero, rowOff = baseOffset + fullBlocks
            for k in 0 ..< tap.count { sum4 += samples4[rowOff] * vWeights[wStart + k]; rowOff += blocks }
            let x = dstBase + (fullBlocks << 2)
            for i in 0 ..< tail { mask[x + i] += sum4[i] * alpha * (1 - mask[x + i]) }
        }
    }
}

private struct ResampleTap {
    let start: Int
    let offset: Int
    let count: Int
}

private struct GlyphResampling {
    let pixels: Range<Int>
    let taps: [ResampleTap]
    let weights: [Float]

    init(from start: CGFloat, length: CGFloat, count: Int, limit: Int, clip: Range<Int>, scratch: inout [CGFloat]) {
        guard start.isFinite, length.isFinite, length > 0, count > 0, limit > 0 else {
            (pixels, taps, weights) = (0 ..< 0, [], [])
            return
        }
        let ratio = CGFloat(count) / length, reach = max(1, ratio)
        pixels = PixelSpan.covering(start, start + length, limit: limit).clamped(to: clip)
        guard !pixels.isEmpty else {
            (taps, weights) = ([], [])
            return
        }
        var builtTaps: [ResampleTap] = []
        builtTaps.reserveCapacity(pixels.count)
        var builtWeights: [Float] = []
        builtWeights.reserveCapacity(pixels.count * max(2, Int(reach.rounded(.up)) * 2 + 1))
        for pixel in pixels {
            let center = (CGFloat(pixel) + 0.5 - start) * ratio - 0.5
            let lower = Int((center - reach).rounded(.up)), upper = Int((center + reach).rounded(.down))
            guard lower <= upper else {
                builtTaps.append(ResampleTap(start: 0, offset: builtWeights.count, count: 0))
                continue
            }
            scratch.removeAll(keepingCapacity: true)
            var total: CGFloat = 0
            for s in lower ... upper {
                let w = reach - abs(CGFloat(s) - center)
                scratch.append(w)
                total += w
            }
            guard total > 0 else {
                builtTaps.append(ResampleTap(start: 0, offset: builtWeights.count, count: 0))
                continue
            }
            let insideLo = max(0, min(count - 1, lower)), insideHi = max(0, min(count - 1, upper))
            let offset = builtWeights.count
            for s in insideLo ... insideHi {
                builtWeights.append((lower <= s && s <= upper) ? Float(scratch[s - lower] / total) : 0)
            }
            builtTaps.append(ResampleTap(start: insideLo, offset: offset, count: insideHi - insideLo + 1))
        }
        (taps, weights) = (builtTaps, builtWeights)
    }
}
