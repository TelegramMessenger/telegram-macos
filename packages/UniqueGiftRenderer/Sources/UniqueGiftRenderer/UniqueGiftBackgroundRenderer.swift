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
        let glyphData = glyph.map(GlyphMaskData.init)
        let fill = layers.fill.map { RasterPaint(fill: $0, bounds: layers.bounds, canvas: canvas, convert: convert) }
        let paints = (fill.map { [$0] } ?? []) + layers.gradients.map { RasterPaint($0, glyphData: glyphData, canvas: canvas, convert: convert) }
        let bytesPerRow = alignedRow(width)
        var bgra = [UInt8](repeating: 0, count: bytesPerRow * height)
        guard !paints.isEmpty else {
            return UniqueGiftPixels(width: width, height: height, bytesPerRow: bytesPerRow, bgra: bgra)
        }
        var line = [UInt32](repeating: 0, count: width)
        var mirrorLine: [UInt32] = []
        var mask = [Float](repeating: 0, count: width)
        var glyphRowScratch: [Float] = []
        let scaledSize = canvas.scaled(layers.bounds).size
        let scaledRadius = layers.cornerRadius * scale
        let fWidth = Float(scaledSize.width), fHeight = Float(scaledSize.height), fRadius = Float(scaledRadius)
        let fullRow = RoundedRow(flatWidth: fWidth)
        let singleSolid = paints.count == 1 && paints[0].isSolid && !paints[0].hasGlyphs
        let singleGlyph = paints.count == 1 && paints[0].hasGlyphs
        let mirrorGradIdx: Int?
        if paints.count >= 2 && paints[0].isSolid && !paints[0].hasGlyphs && !paints[1].isSolid && !paints[1].hasGlyphs && paints[1].mirrorSumY != nil {
            mirrorGradIdx = 1
        } else if paints.count >= 1 && !paints[0].isSolid && !paints[0].hasGlyphs && paints[0].mirrorSumY != nil {
            mirrorGradIdx = 0
        } else {
            mirrorGradIdx = nil
        }
        let trailingGlyphIdx: Int? = mirrorGradIdx.flatMap { gIdx in
            paints.count == gIdx + 2 && paints[gIdx + 1].hasGlyphs ? gIdx + 1 : nil
        }
        let pairableMirror = mirrorGradIdx != nil && (trailingGlyphIdx != nil || paints.count == (mirrorGradIdx ?? 0) + 1)
        var rowDone = pairableMirror ? [Bool](repeating: false, count: height) : []
        if pairableMirror && trailingGlyphIdx != nil {
            mirrorLine = [UInt32](repeating: 0, count: width)
        }
        var flatFillReady = false

        @inline(__always)
        func isFlatRow(_ row: Int) -> Bool {
            let fy = Float(row)
            let y0 = fy + 0.0625
            let y7 = fy + 0.9375
            return y7 < fHeight && y0 >= fRadius && (fHeight - y7) >= fRadius
        }

        @inline(__always)
        func canPairMirror(_ row: Int, _ mRow: Int, gradIdx: Int) -> Bool {
            guard mRow > row && mRow < height && isFlatRow(mRow) else { return false }
            let g = paints[gradIdx]
            guard g.rows.contains(row) && g.isFullVertical(row) && g.rows.contains(mRow) && g.isFullVertical(mRow) else { return false }
            if gradIdx == 1 {
                let f = paints[0]
                guard f.rows.contains(row) && f.isFullVertical(row) && f.rows.contains(mRow) && f.isFullVertical(mRow) else { return false }
            }
            return true
        }

        @inline(__always)
        func paintBackdrop(row: Int, shape: RoundedRow, count: Int, line: inout [UInt32]) {
            if !paints[0].overwritesAll(row: row, shape: shape, width: width) {
                Self.fillLine(&line, range: 0 ..< width, value: 0)
            }
            for paintIndex in 0 ..< count {
                let paint = paints[paintIndex]
                guard paint.rows.contains(row) else { continue }
                if paintIndex == 0 && count > 1 && paint.isSolid && !paint.hasGlyphs && paints[1].rows.contains(row) && !paints[1].hasGlyphs {
                    let skipInner = paints[1].solidInnerRange(row: row, shape: shape)
                    if !skipInner.isEmpty {
                        paint.blend(into: &line, row: row, shape: shape, mask: &mask, scratch: &glyphRowScratch, skipInner: skipInner)
                        continue
                    }
                }
                paint.blend(into: &line, row: row, shape: shape, mask: &mask, scratch: &glyphRowScratch)
            }
        }

        for row in 0 ..< height {
            if pairableMirror && rowDone[row] { continue }
            let isFlat = isFlatRow(row)
            let shape = isFlat ? fullRow : RoundedRow(row, width: fWidth, height: fHeight, radius: fRadius)
            if singleGlyph {
                let paint = paints[0]
                guard paint.rows.contains(row) else { continue }
                let rowOff = row * bytesPerRow
                var anyDirty = false
                paint.forEachGlyphSpan(row: row) { span in
                    anyDirty = true
                    Self.fillLine(&line, range: span, value: 0)
                }
                guard anyDirty else { continue }
                paint.blend(into: &line, row: row, shape: shape, mask: &mask, scratch: &glyphRowScratch, destIsZero: true)
                paint.forEachGlyphSpan(row: row) { span in
                    Self.writeRow(line, to: &bgra, rowOffset: rowOff, range: span)
                }
                continue
            }
            if singleSolid && isFlat && paints[0].rows.contains(row) && paints[0].isFullVertical(row) {
                if !flatFillReady {
                    if !paints[0].overwritesAll(row: row, shape: shape, width: width) {
                        Self.fillLine(&line, range: 0 ..< width, value: 0)
                    }
                    paints[0].blend(into: &line, row: row, shape: shape, mask: &mask, scratch: &glyphRowScratch)
                    flatFillReady = true
                }
                Self.writeRow(line, to: &bgra, rowOffset: row * bytesPerRow, range: 0 ..< width)
                continue
            }
            flatFillReady = false
            if pairableMirror && isFlat, let gIdx = mirrorGradIdx, let mSumY = paints[gIdx].mirrorSumY {
                let mRow = mSumY - row
                if canPairMirror(row, mRow, gradIdx: gIdx) {
                    paintBackdrop(row: row, shape: shape, count: gIdx + 1, line: &line)
                    if let gpIdx = trailingGlyphIdx {
                        let gp = paints[gpIdx]
                        let hasA = gp.hasGlyphWork(row: row)
                        let hasB = gp.hasGlyphWork(row: mRow)
                        if !hasA && !hasB {
                            Self.writeRow(line, to: &bgra, rowOffset: row * bytesPerRow, range: 0 ..< width)
                            Self.writeRow(line, to: &bgra, rowOffset: mRow * bytesPerRow, range: 0 ..< width)
                        } else if !hasA {
                            Self.writeRow(line, to: &bgra, rowOffset: row * bytesPerRow, range: 0 ..< width)
                            gp.blend(into: &line, row: mRow, shape: shape, mask: &mask, scratch: &glyphRowScratch)
                            Self.writeRow(line, to: &bgra, rowOffset: mRow * bytesPerRow, range: 0 ..< width)
                        } else if !hasB {
                            Self.writeRow(line, to: &bgra, rowOffset: mRow * bytesPerRow, range: 0 ..< width)
                            gp.blend(into: &line, row: row, shape: shape, mask: &mask, scratch: &glyphRowScratch)
                            Self.writeRow(line, to: &bgra, rowOffset: row * bytesPerRow, range: 0 ..< width)
                        } else {
                            Self.copyLine(line, to: &mirrorLine, width: width)
                            gp.blend(into: &line, row: row, shape: shape, mask: &mask, scratch: &glyphRowScratch)
                            Self.writeRow(line, to: &bgra, rowOffset: row * bytesPerRow, range: 0 ..< width)
                            gp.blend(into: &mirrorLine, row: mRow, shape: shape, mask: &mask, scratch: &glyphRowScratch)
                            Self.writeRow(mirrorLine, to: &bgra, rowOffset: mRow * bytesPerRow, range: 0 ..< width)
                        }
                    } else {
                        Self.writeRow(line, to: &bgra, rowOffset: row * bytesPerRow, range: 0 ..< width)
                        Self.writeRow(line, to: &bgra, rowOffset: mRow * bytesPerRow, range: 0 ..< width)
                    }
                    rowDone[mRow] = true
                    continue
                }
            }
            paintBackdrop(row: row, shape: shape, count: paints.count, line: &line)
            Self.writeRow(line, to: &bgra, rowOffset: row * bytesPerRow, range: 0 ..< width)
        }
        return UniqueGiftPixels(width: width, height: height, bytesPerRow: bytesPerRow, bgra: bgra)
    }

    @inline(__always)
    fileprivate static func fillLine(_ line: inout [UInt32], range: Range<Int>, value: UInt32) {
        #if compiler(>=6.4) && _endian(little)
        if #available(macOS 26.0, *) {
            var span = line.mutableSpan
            for x in range { span[x] = value }
            return
        }
        #endif
        for x in range { line[x] = value }
    }

    @inline(__always)
    private static func copyLine(_ src: [UInt32], to dst: inout [UInt32], width: Int) {
        #if compiler(>=6.4) && _endian(little)
        if #available(macOS 26.0, *) {
            let s = src.span
            var dSpan = dst.mutableSpan
            var d = dSpan.mutableBytes
            var x = 0
            while x + 4 <= width {
                let v = SIMD4<UInt32>(s[x], s[x + 1], s[x + 2], s[x + 3])
                d.storeBytes(of: v, toByteOffset: x * 4, as: SIMD4<UInt32>.self)
                x += 4
            }
            while x < width {
                d.storeBytes(of: s[x], toByteOffset: x * 4, as: UInt32.self)
                x += 1
            }
            return
        }
        #endif
        for x in 0 ..< width { dst[x] = src[x] }
    }

    @inline(__always)
    private static func writeRow(_ line: [UInt32], to bgra: inout [UInt8], rowOffset: Int, range: Range<Int>) {
        #if compiler(>=6.4) && _endian(little)
        if #available(macOS 26.0, *) {
            let src = line.span
            var bgraSpan = bgra.mutableSpan
            var raw = bgraSpan.mutableBytes
            var x = range.lowerBound
            let end = range.upperBound
            while x + 4 <= end {
                let v = SIMD4<UInt32>(src[x], src[x + 1], src[x + 2], src[x + 3])
                raw.storeBytes(of: v, toByteOffset: rowOffset + x * 4, as: SIMD4<UInt32>.self)
                x += 4
            }
            while x < end {
                raw.storeBytes(of: src[x], toByteOffset: rowOffset + x * 4, as: UInt32.self)
                x += 1
            }
            return
        }
        #endif
        var position = rowOffset + range.lowerBound * 4
        for x in range {
            let pixel = line[x]
            bgra[position] = UInt8(truncatingIfNeeded: pixel)
            bgra[position + 1] = UInt8(truncatingIfNeeded: pixel >> 8)
            bgra[position + 2] = UInt8(truncatingIfNeeded: pixel >> 16)
            bgra[position + 3] = UInt8(truncatingIfNeeded: pixel >> 24)
            position += 4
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
    private let left: SIMD8<Float>
    private let right: SIMD8<Float>
    let solid: Range<Int>

    init(flatWidth width: Float) {
        left = .zero
        right = SIMD8(repeating: width)
        let end = Int(width.rounded(.down))
        solid = 0 ..< max(0, end)
    }

    init(_ row: Int, width: Float, height: Float, radius: Float) {
        let y = Float(row) + Self.samples
        let inside = y .< height
        if any(inside) {
            let radiusVec = SIMD8<Float>(repeating: radius)
            let depth = pointwiseMax(.zero, radiusVec - pointwiseMin(y, SIMD8(repeating: height) - y))
            let l = radiusVec - (radiusVec * radiusVec - depth * depth).squareRoot()
            let r = SIMD8(repeating: width) - l
            left = SIMD8<Float>.zero.replacing(with: l, where: inside)
            right = SIMD8<Float>.zero.replacing(with: r, where: inside)
        } else {
            left = .zero
            right = .zero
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

private struct GlyphMaskData {
    let width: Int
    let height: Int
    let yBlocks: Int
    let blockMinX: [Int]
    let blockMaxX: [Int]
    let nonZeroMinY: Int
    let nonZeroMaxY: Int
    let transposed8: [SIMD8<Float>]

    init(_ glyph: UniqueGiftGlyphMask) {
        let w = glyph.width, h = glyph.height
        let ybCount = (h + 7) >> 3
        width = w
        height = h
        yBlocks = ybCount
        var bMin = [Int](repeating: w, count: ybCount)
        var bMax = [Int](repeating: 0, count: ybCount)
        var minY = h, maxY = -1
        var col8 = [SIMD8<Float>](repeating: .zero, count: w * ybCount)
        let alpha = glyph.alpha
        for yb in 0 ..< ybCount {
            let y0 = yb << 3
            let yEnd = min(h, y0 + 8)
            var rMin = w, rMax = 0
            for y in y0 ..< yEnd {
                let base = y * w
                var lo = 0
                while lo < w && alpha[base + lo] == 0 { lo += 1 }
                if lo < w {
                    var hi = w
                    while hi > lo && alpha[base + hi - 1] == 0 { hi -= 1 }
                    if lo < rMin { rMin = lo }
                    if hi > rMax { rMax = hi }
                    if y < minY { minY = y }
                    maxY = y
                    let lane = y - y0
                    for x in lo ..< hi {
                        let v = alpha[base + x]
                        if v != 0 { col8[x * ybCount + yb][lane] = Float(v) }
                    }
                }
            }
            bMin[yb] = rMin
            bMax[yb] = rMax
        }
        blockMinX = bMin
        blockMaxX = bMax
        nonZeroMinY = minY
        nonZeroMaxY = maxY
        transposed8 = col8
    }
}

private struct HorizontalCacheKey: Hashable {
    let phaseBits: UInt64
    let widthBits: UInt64
}

private struct HorizontalGlyphCacheEntry {
    let firstRow: Int
    let columnCount: Int
    let rowActive: [Bool]
    let samples: [Float]
}

private struct RasterPaint {
    private static let steps = 1024
    private static let lutSize = 2048
    private static let conversions = 16

    let rows: Range<Int>
    let isSolid: Bool
    let hasGlyphs: Bool
    let mirrorSumY: Int?
    private let columns: Range<Int>
    private let clip: CGRect
    private let clipInside: Range<Int>
    private let ramp: [SIMD4<Float>]
    private let packed: [UInt32]
    private let center: SIMD2<Float>
    private let slope: SIMD2<Float>
    private let invSlopeX: Float
    private let edgeIsZero: Bool
    private let mirrorSumX: Int?
    private let glyphs: [PlacedGlyph]
    private let rowGlyphOffsets: [Int]
    private let rowGlyphIndices: [Int]
    private let rowGlyphOverwrite: [Bool]
    private let rowSpanOffsets: [Int]
    private let rowSpanBounds: [Int]

    private init(ramp: [SIMD4<Float>], clip: CGRect, center: SIMD2<Float>, slope: SIMD2<Float>, glyphs: [PlacedGlyph]?, canvas: RasterCanvas) {
        self.clip = clip
        self.center = center
        self.slope = slope
        isSolid = slope == SIMD2()
        invSlopeX = slope.x > 0 ? 1 / slope.x : 0
        if isSolid {
            self.ramp = ramp
            packed = [Self.pack(ramp[0])]
        } else {
            let edgeColor = ramp[Self.steps]
            var paddedRamp = ramp
            paddedRamp.append(contentsOf: repeatElement(edgeColor, count: Self.lutSize - ramp.count))
            self.ramp = paddedRamp
            if glyphs == nil {
                let edgePx = Self.pack(edgeColor)
                var paddedPacked = [UInt32](repeating: edgePx, count: Self.lutSize)
                for i in 0 ... Self.steps { paddedPacked[i] = Self.pack(ramp[i]) }
                packed = paddedPacked
            } else {
                packed = []
            }
        }
        columns = PixelSpan.covering(clip.left, clip.right, limit: canvas.width)
        rows = PixelSpan.covering(clip.top, clip.bottom, limit: canvas.height)
        clipInside = PixelSpan.inside(clip.left, clip.right, columns)
        edgeIsZero = !isSolid && ramp[Self.steps] == .zero
        if !isSolid && slope.x > 0 && canvas.width <= 4_000_000 {
            let twiceX = center.x * 2
            mirrorSumX = (twiceX.isFinite && twiceX == floor(twiceX) && abs(twiceX) < 4_000_000) ? Int(twiceX) - 1 : nil
        } else {
            mirrorSumX = nil
        }
        if !isSolid && slope.y > 0 && canvas.height <= 4_000_000 {
            let twiceY = center.y * 2
            mirrorSumY = (twiceY.isFinite && twiceY == floor(twiceY) && abs(twiceY) < 4_000_000) ? Int(twiceY) - 1 : nil
        } else {
            mirrorSumY = nil
        }
        if let glyphs {
            hasGlyphs = true
            let active = glyphs.filter { !$0.isEmpty }
            self.glyphs = active
            let rowCount = rows.count
            var counts = [Int](repeating: 0, count: rowCount)
            var glyphRowLists: [[Int]] = []
            glyphRowLists.reserveCapacity(active.count)
            for g in active {
                let clipped = g.rows.clamped(to: rows)
                let gLo = max(columns.lowerBound, g.columns.lowerBound)
                let gHi = min(columns.upperBound, g.columns.upperBound)
                var hitRows: [Int] = []
                if gLo < gHi && !clipped.isEmpty {
                    hitRows.reserveCapacity(clipped.count)
                    for r in clipped where g.hasActiveRow(r) {
                        let ri = r - rows.lowerBound
                        hitRows.append(ri)
                        counts[ri] += 1
                    }
                }
                glyphRowLists.append(hitRows)
            }
            var offsets = [Int](repeating: 0, count: rowCount + 1)
            for ri in 0 ..< rowCount { offsets[ri + 1] = offsets[ri] + counts[ri] }
            let totalEntries = offsets[rowCount]
            var indices = [Int](repeating: 0, count: totalEntries)
            var cursor = offsets
            for (gi, hitRows) in glyphRowLists.enumerated() {
                for ri in hitRows {
                    indices[cursor[ri]] = gi
                    cursor[ri] += 1
                }
            }
            var overwrite = [Bool](repeating: true, count: totalEntries)
            var spanOffsets = [Int](repeating: 0, count: rowCount + 1)
            var spanBounds: [Int] = []
            spanBounds.reserveCapacity(totalEntries * 2)
            var intervals: [(Int, Int)] = []
            for ri in 0 ..< rowCount {
                let s0 = offsets[ri], s1 = offsets[ri + 1]
                if s0 < s1 {
                    intervals.removeAll(keepingCapacity: true)
                    for pos in s0 ..< s1 {
                        let g = active[indices[pos]]
                        let lo = max(columns.lowerBound, g.columns.lowerBound)
                        let hi = min(columns.upperBound, g.columns.upperBound)
                        var overlapsPrior = false
                        for (pLo, pHi) in intervals where lo < pHi && hi > pLo {
                            overlapsPrior = true
                            break
                        }
                        overwrite[pos] = !overlapsPrior
                        intervals.append((lo, hi))
                    }
                    if intervals.count > 1 {
                        intervals.sort { $0.0 < $1.0 }
                    }
                    var curLo = intervals[0].0
                    var curHi = intervals[0].1
                    for idx in 1 ..< intervals.count {
                        let (lo, hi) = intervals[idx]
                        if lo <= curHi {
                            if hi > curHi { curHi = hi }
                        } else {
                            spanBounds.append(curLo)
                            spanBounds.append(curHi)
                            curLo = lo
                            curHi = hi
                        }
                    }
                    spanBounds.append(curLo)
                    spanBounds.append(curHi)
                }
                spanOffsets[ri + 1] = spanBounds.count >> 1
            }
            rowGlyphOffsets = offsets
            rowGlyphIndices = indices
            rowGlyphOverwrite = overwrite
            rowSpanOffsets = spanOffsets
            rowSpanBounds = spanBounds
        } else {
            hasGlyphs = false
            self.glyphs = []
            rowGlyphOffsets = []
            rowGlyphIndices = []
            rowGlyphOverwrite = []
            rowSpanOffsets = []
            rowSpanBounds = []
        }
    }

    init(fill: UInt32, bounds: CGRect, canvas: RasterCanvas, convert: UniqueGiftBackgroundRenderer.ColorConversion) {
        let color = SIMD4<Float>(SIMD4(convert(UniqueGiftBackgroundRenderer.components(fill)), 1) * 255)
        self.init(ramp: [color], clip: canvas.scaled(bounds), center: SIMD2(), slope: SIMD2(), glyphs: nil, canvas: canvas)
    }

    init(_ layer: UniqueGiftGradientLayer, glyphData: GlyphMaskData?, canvas: RasterCanvas, convert: UniqueGiftBackgroundRenderer.ColorConversion) {
        let ellipse = canvas.scaled(CGRect(origin: layer.ellipse.center, size: layer.ellipse.radii))
        let scaledClip = canvas.scaled(layer.clip)
        let center = SIMD2(Float(ellipse.left), Float(ellipse.top))
        let slope = SIMD2(1 / Float(ellipse.size.width), 1 / Float(ellipse.size.height))
        let ramp = Self.ramp(layer.stops, convert: convert)
        let clipCols = PixelSpan.covering(scaledClip.left, scaledClip.right, limit: canvas.width)
        let clipRows = PixelSpan.covering(scaledClip.top, scaledClip.bottom, limit: canvas.height)
        let edgeZero = slope != SIMD2() && ramp[Self.steps] == .zero
        let glyphs: [PlacedGlyph]? = layer.glyphMask.map { items in
            guard let glyphData else { return [] }
            var cache: [HorizontalCacheKey: HorizontalGlyphCacheEntry] = [:]
            var result: [PlacedGlyph] = []
            result.reserveCapacity(items.count)
            for item in items {
                let f = canvas.scaled(item.frame)
                guard f.left.isFinite, f.top.isFinite, f.size.width.isFinite, f.size.height.isFinite, f.size.width > 0, f.size.height > 0 else { continue }
                let gCols = PixelSpan.covering(f.left, f.right, limit: canvas.width).clamped(to: clipCols)
                let gRows = PixelSpan.covering(f.top, f.bottom, limit: canvas.height).clamped(to: clipRows)
                guard !gCols.isEmpty, !gRows.isEmpty else { continue }
                if edgeZero {
                    let nearX = min(max(center.x, Float(gCols.lowerBound) + 0.5), Float(gCols.upperBound - 1) + 0.5)
                    let nearY = min(max(center.y, Float(gRows.lowerBound) + 0.5), Float(gRows.upperBound - 1) + 0.5)
                    let dx = (nearX - center.x) * slope.x, dy = (nearY - center.y) * slope.y
                    if dx * dx + dy * dy >= 1 { continue }
                }
                result.append(PlacedGlyph(glyphData, frame: f, alpha: item.alpha, canvas: canvas, cache: &cache))
            }
            return result
        }
        self.init(ramp: ramp, clip: scaledClip, center: center, slope: slope, glyphs: glyphs, canvas: canvas)
    }

    @inline(__always)
    func isFullVertical(_ row: Int) -> Bool {
        PixelSpan.coverage(row, clip.top, clip.bottom) == 1
    }

    @inline(__always)
    func hasGlyphWork(row: Int) -> Bool {
        guard hasGlyphs, rows.contains(row) else { return false }
        let ri = row - rows.lowerBound
        let sp0 = rowSpanOffsets[ri], sp1 = rowSpanOffsets[ri + 1]
        guard sp0 < sp1 else { return false }
        if !edgeIsZero { return true }
        let dy = (Float(row) + 0.5 - center.y) * slope.y
        let sq = dy * dy
        guard sq < 1 else { return false }
        let chord = ellipseChord(square: sq, in: rowSpanBounds[sp0 * 2] ..< rowSpanBounds[(sp1 - 1) * 2 + 1])
        return !chord.isEmpty
    }

    @inline(__always)
    func forEachGlyphSpan(row: Int, _ body: (Range<Int>) -> Void) {
        guard hasGlyphs, rows.contains(row) else { return }
        let ri = row - rows.lowerBound
        let sp0 = rowSpanOffsets[ri], sp1 = rowSpanOffsets[ri + 1]
        guard sp0 < sp1 else { return }
        var cLo = rowSpanBounds[sp0 * 2]
        var cHi = rowSpanBounds[(sp1 - 1) * 2 + 1]
        if edgeIsZero {
            let dy = (Float(row) + 0.5 - center.y) * slope.y
            let sq = dy * dy
            guard sq < 1 else { return }
            let chord = ellipseChord(square: sq, in: cLo ..< cHi)
            cLo = chord.lowerBound
            cHi = chord.upperBound
            guard cLo < cHi else { return }
        }
        for si in sp0 ..< sp1 {
            let lo = max(cLo, rowSpanBounds[si * 2])
            let hi = min(cHi, rowSpanBounds[si * 2 + 1])
            if lo < hi { body(lo ..< hi) }
        }
    }

    @inline(__always)
    func solidInnerRange(row: Int, shape: RoundedRow) -> Range<Int> {
        guard !hasGlyphs, PixelSpan.coverage(row, clip.top, clip.bottom) == 1 else {
            return columns.lowerBound ..< columns.lowerBound
        }
        return shape.solid.clamped(to: clipInside)
    }

    @inline(__always)
    func overwritesAll(row: Int, shape: RoundedRow, width: Int) -> Bool {
        guard !hasGlyphs, rows.contains(row), PixelSpan.coverage(row, clip.top, clip.bottom) == 1 else { return false }
        let inner = shape.solid.clamped(to: clipInside)
        return inner.lowerBound == 0 && inner.upperBound == width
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
    private static func floorIntNonNeg(_ u: Float) -> Int {
        let z = u + 8388608.0
        let r = z - 8388608.0
        return Int(z.bitPattern & 0x7ff) &- (r > u ? 1 : 0)
    }

    @inline(__always)
    private static func pack(_ color: SIMD4<Float>) -> UInt32 {
        let c = color + SIMD4<Float>(repeating: 0.5)
        return UInt32(c.w) << 24 | UInt32(c.x) << 16 | UInt32(c.y) << 8 | UInt32(c.z)
    }

    @inline(__always)
    private static func unpack(_ pixel: UInt32) -> SIMD4<Float> {
        SIMD4(Float((pixel >> 16) & 0xff), Float((pixel >> 8) & 0xff), Float(pixel & 0xff), Float(pixel >> 24))
    }

    @inline(__always)
    private func ellipseChord(square: Float, in range: Range<Int>) -> Range<Int> {
        guard square < 1, !range.isEmpty else { return range.lowerBound ..< range.lowerBound }
        if slope.x == 0 && center.x.isFinite { return range }
        guard slope.x > 0, slope.x.isFinite, center.x.isFinite else { return range.lowerBound ..< range.lowerBound }
        let half = (1 - square).squareRoot() * invSlopeX
        var lo = range.lowerBound
        var hi = range.upperBound
        if half.isFinite {
            let loF = floor(center.x - half)
            if loF >= Float(hi) { return lo ..< lo }
            if loF > Float(lo) { lo = max(lo, Int(loF) - 1) }
            let hiF = ceil(center.x + half)
            if hiF <= Float(lo) { return lo ..< lo }
            if hiF < Float(hi) { hi = min(hi, Int(hiF) + 1) }
        }
        guard lo < hi else { return range.lowerBound ..< range.lowerBound }
        while lo < hi {
            let dx = (Float(lo) + 0.5 - center.x) * slope.x
            if dx * dx + square < 1 { break }
            lo += 1
        }
        while hi > lo {
            let dx = (Float(hi - 1) + 0.5 - center.x) * slope.x
            if dx * dx + square < 1 { break }
            hi -= 1
        }
        return lo ..< hi
    }

    @inline(__always)
    private func stepAt(_ x: Int, square: Float) -> Int {
        let dx = (Float(x) + 0.5 - center.x) * slope.x
        let d2 = dx * dx + square
        if d2 >= 1 { return Self.steps }
        return Self.floorIntNonNeg(d2.squareRoot() * Float(Self.steps) + 0.5)
    }

    @inline(__always)
    private func stepVec8(_ x: Int, sq8: SIMD8<Float>, cx8: SIMD8<Float>, sx8: SIMD8<Float>) -> SIMD8<Float> {
        let first8 = SIMD8<Float>(0, 1, 2, 3, 4, 5, 6, 7)
        let half8 = SIMD8<Float>(repeating: 0.5)
        let one8 = SIMD8<Float>(repeating: 1)
        let steps8 = SIMD8<Float>(repeating: Float(Self.steps))
        let magic = SIMD8<Float>(repeating: 8388608.0)
        let dx = (Float(x) + first8 + half8 - cx8) * sx8
        let s = (dx * dx + sq8).squareRoot() * steps8 + half8
        let z0 = s + magic
        let r = z0 - magic
        return (r - SIMD8<Float>.zero.replacing(with: one8, where: r .> s)) + magic
    }

    @inline(__always)
    private func fillGradientSpan(into line: inout [UInt32], range: Range<Int>, square: Float) {
        guard !range.isEmpty else { return }
        let edgePixel = packed[Self.steps]
        if square >= 1 {
            UniqueGiftBackgroundRenderer.fillLine(&line, range: range, value: edgePixel)
            return
        }
        let chord = ellipseChord(square: square, in: range)
        let sq8 = SIMD8<Float>(repeating: square)
        let cx8 = SIMD8<Float>(repeating: center.x)
        let sx8 = SIMD8<Float>(repeating: slope.x)

        #if compiler(>=6.4) && _endian(little)
        if #available(macOS 26.0, *) {
            var dst = line.mutableSpan
            let lut = packed.span
            if chord.isEmpty {
                for x in range { dst[x] = edgePixel }
                return
            }
            for x in range.lowerBound ..< chord.lowerBound { dst[x] = edgePixel }
            for x in chord.upperBound ..< range.upperBound { dst[x] = edgePixel }
            if let mSum = mirrorSumX {
                let symLo = max(chord.lowerBound, mSum - chord.upperBound + 1)
                let symHi = min(chord.upperBound, mSum - chord.lowerBound + 1)
                let symMid = (symLo + symHi) >> 1
                var x = chord.lowerBound
                while x < symLo { dst[x] = lut[stepAt(x, square: square)]; x += 1 }
                if symLo < symHi {
                    x = symLo
                    while x + 8 <= symMid {
                        let z = stepVec8(x, sq8: sq8, cx8: cx8, sx8: sx8)
                        let p0 = lut[Int(z[0].bitPattern & 0x7ff)]
                        let p1 = lut[Int(z[1].bitPattern & 0x7ff)]
                        let p2 = lut[Int(z[2].bitPattern & 0x7ff)]
                        let p3 = lut[Int(z[3].bitPattern & 0x7ff)]
                        let p4 = lut[Int(z[4].bitPattern & 0x7ff)]
                        let p5 = lut[Int(z[5].bitPattern & 0x7ff)]
                        let p6 = lut[Int(z[6].bitPattern & 0x7ff)]
                        let p7 = lut[Int(z[7].bitPattern & 0x7ff)]
                        dst[x] = p0; dst[x + 1] = p1; dst[x + 2] = p2; dst[x + 3] = p3
                        dst[x + 4] = p4; dst[x + 5] = p5; dst[x + 6] = p6; dst[x + 7] = p7
                        let m = mSum - x
                        dst[m] = p0; dst[m - 1] = p1; dst[m - 2] = p2; dst[m - 3] = p3
                        dst[m - 4] = p4; dst[m - 5] = p5; dst[m - 6] = p6; dst[m - 7] = p7
                        x += 8
                    }
                    let halfEnd = (symLo + symHi + 1) >> 1
                    while x < halfEnd {
                        let px = lut[stepAt(x, square: square)]
                        dst[x] = px
                        dst[mSum - x] = px
                        x += 1
                    }
                    x = symHi
                }
                while x < chord.upperBound { dst[x] = lut[stepAt(x, square: square)]; x += 1 }
            } else {
                var x = chord.lowerBound
                while x + 8 <= chord.upperBound {
                    let z = stepVec8(x, sq8: sq8, cx8: cx8, sx8: sx8)
                    dst[x] = lut[Int(z[0].bitPattern & 0x7ff)]
                    dst[x + 1] = lut[Int(z[1].bitPattern & 0x7ff)]
                    dst[x + 2] = lut[Int(z[2].bitPattern & 0x7ff)]
                    dst[x + 3] = lut[Int(z[3].bitPattern & 0x7ff)]
                    dst[x + 4] = lut[Int(z[4].bitPattern & 0x7ff)]
                    dst[x + 5] = lut[Int(z[5].bitPattern & 0x7ff)]
                    dst[x + 6] = lut[Int(z[6].bitPattern & 0x7ff)]
                    dst[x + 7] = lut[Int(z[7].bitPattern & 0x7ff)]
                    x += 8
                }
                while x < chord.upperBound { dst[x] = lut[stepAt(x, square: square)]; x += 1 }
            }
            return
        }
        #endif
        if chord.isEmpty {
            for x in range { line[x] = edgePixel }
            return
        }
        for x in range.lowerBound ..< chord.lowerBound { line[x] = edgePixel }
        for x in chord.upperBound ..< range.upperBound { line[x] = edgePixel }
        if let mSum = mirrorSumX {
            let symLo = max(chord.lowerBound, mSum - chord.upperBound + 1)
            let symHi = min(chord.upperBound, mSum - chord.lowerBound + 1)
            let symMid = (symLo + symHi) >> 1
            var x = chord.lowerBound
            while x < symLo { line[x] = packed[stepAt(x, square: square)]; x += 1 }
            if symLo < symHi {
                x = symLo
                while x + 8 <= symMid {
                    let z = stepVec8(x, sq8: sq8, cx8: cx8, sx8: sx8)
                    let p0 = packed[Int(z[0].bitPattern & 0x7ff)]
                    let p1 = packed[Int(z[1].bitPattern & 0x7ff)]
                    let p2 = packed[Int(z[2].bitPattern & 0x7ff)]
                    let p3 = packed[Int(z[3].bitPattern & 0x7ff)]
                    let p4 = packed[Int(z[4].bitPattern & 0x7ff)]
                    let p5 = packed[Int(z[5].bitPattern & 0x7ff)]
                    let p6 = packed[Int(z[6].bitPattern & 0x7ff)]
                    let p7 = packed[Int(z[7].bitPattern & 0x7ff)]
                    line[x] = p0; line[x + 1] = p1; line[x + 2] = p2; line[x + 3] = p3
                    line[x + 4] = p4; line[x + 5] = p5; line[x + 6] = p6; line[x + 7] = p7
                    let m = mSum - x
                    line[m] = p0; line[m - 1] = p1; line[m - 2] = p2; line[m - 3] = p3
                    line[m - 4] = p4; line[m - 5] = p5; line[m - 6] = p6; line[m - 7] = p7
                    x += 8
                }
                let halfEnd = (symLo + symHi + 1) >> 1
                while x < halfEnd {
                    let px = packed[stepAt(x, square: square)]
                    line[x] = px
                    line[mSum - x] = px
                    x += 1
                }
                x = symHi
            }
            while x < chord.upperBound { line[x] = packed[stepAt(x, square: square)]; x += 1 }
        } else {
            var x = chord.lowerBound
            while x + 8 <= chord.upperBound {
                let z = stepVec8(x, sq8: sq8, cx8: cx8, sx8: sx8)
                line[x] = packed[Int(z[0].bitPattern & 0x7ff)]
                line[x + 1] = packed[Int(z[1].bitPattern & 0x7ff)]
                line[x + 2] = packed[Int(z[2].bitPattern & 0x7ff)]
                line[x + 3] = packed[Int(z[3].bitPattern & 0x7ff)]
                line[x + 4] = packed[Int(z[4].bitPattern & 0x7ff)]
                line[x + 5] = packed[Int(z[5].bitPattern & 0x7ff)]
                line[x + 6] = packed[Int(z[6].bitPattern & 0x7ff)]
                line[x + 7] = packed[Int(z[7].bitPattern & 0x7ff)]
                x += 8
            }
            while x < chord.upperBound { line[x] = packed[stepAt(x, square: square)]; x += 1 }
        }
    }

    func blend(into line: inout [UInt32], row: Int, shape: RoundedRow, mask: inout [Float], scratch: inout [Float], skipInner: Range<Int>? = nil, destIsZero: Bool = false) {
        let vertical = PixelSpan.coverage(row, clip.top, clip.bottom)
        let dy = isSolid ? 0 : (Float(row) + 0.5 - center.y) * slope.y
        let square = dy * dy

        @inline(__always)
        func blendPixel(_ x: Int, _ coverage: Float) {
            let src = isSolid ? ramp[0] : ramp[stepAt(x, square: square)]
            let color = src * coverage
            if destIsZero {
                line[x] = Self.pack(color)
            } else {
                line[x] = Self.pack(color + Self.unpack(line[x]) * (1 - color.w / 255))
            }
        }

        if hasGlyphs {
            if edgeIsZero && square >= 1 { return }
            let ri = row - rows.lowerBound
            let sp0 = rowSpanOffsets[ri], sp1 = rowSpanOffsets[ri + 1]
            guard sp0 < sp1 else { return }
            var cLo = rowSpanBounds[sp0 * 2]
            var cHi = rowSpanBounds[(sp1 - 1) * 2 + 1]
            if edgeIsZero {
                let chord = ellipseChord(square: square, in: cLo ..< cHi)
                cLo = chord.lowerBound
                cHi = chord.upperBound
                guard cLo < cHi else { return }
            }
            for si in sp0 ..< sp1 {
                let a = max(cLo, rowSpanBounds[si * 2])
                let b = min(cHi, rowSpanBounds[si * 2 + 1])
                if a < b { for x in a ..< b { mask[x] = 0 } }
            }
            let gStart = rowGlyphOffsets[ri], gEnd = rowGlyphOffsets[ri + 1]
            for gi in gStart ..< gEnd {
                let g = glyphs[rowGlyphIndices[gi]]
                if g.columns.lowerBound < cHi && g.columns.upperBound > cLo {
                    g.screen(onto: &mask, row: row, clipLo: cLo, clipHi: cHi, scratch: &scratch, overwrite: rowGlyphOverwrite[gi])
                }
            }
            let inner = shape.solid.clamped(to: clipInside)
            for si in sp0 ..< sp1 {
                let lo = max(cLo, rowSpanBounds[si * 2])
                let hi = min(cHi, rowSpanBounds[si * 2 + 1])
                guard lo < hi else { continue }
                let midLo = max(lo, inner.lowerBound), midHi = min(hi, inner.upperBound)
                if midLo < midHi {
                    for x in lo ..< midLo where mask[x] > 0 {
                        blendPixel(x, mask[x] * vertical * shape.coverage(x) * PixelSpan.coverage(x, clip.left, clip.right))
                    }
                    if vertical == 1 {
                        #if compiler(>=6.4) && _endian(little)
                        if #available(macOS 26.0, *) {
                            let mSpan = mask.span
                            let rSpan = ramp.span
                            var lSpan = line.mutableSpan
                            if destIsZero {
                                if isSolid {
                                    let s0 = rSpan[0]
                                    for x in midLo ..< midHi {
                                        let cov = mSpan[x]
                                        if cov > 0 { lSpan[x] = Self.pack(s0 * cov) }
                                    }
                                } else {
                                    for x in midLo ..< midHi {
                                        let cov = mSpan[x]
                                        if cov > 0 { lSpan[x] = Self.pack(rSpan[stepAt(x, square: square)] * cov) }
                                    }
                                }
                            } else {
                                if isSolid {
                                    let s0 = rSpan[0]
                                    for x in midLo ..< midHi {
                                        let cov = mSpan[x]
                                        if cov > 0 {
                                            let color = s0 * cov
                                            lSpan[x] = Self.pack(color + Self.unpack(lSpan[x]) * (1 - color.w / 255))
                                        }
                                    }
                                } else {
                                    for x in midLo ..< midHi {
                                        let cov = mSpan[x]
                                        if cov > 0 {
                                            let color = rSpan[stepAt(x, square: square)] * cov
                                            lSpan[x] = Self.pack(color + Self.unpack(lSpan[x]) * (1 - color.w / 255))
                                        }
                                    }
                                }
                            }
                        } else {
                            for x in midLo ..< midHi where mask[x] > 0 { blendPixel(x, mask[x]) }
                        }
                        #else
                        for x in midLo ..< midHi where mask[x] > 0 { blendPixel(x, mask[x]) }
                        #endif
                    } else {
                        for x in midLo ..< midHi where mask[x] > 0 {
                            blendPixel(x, mask[x] * vertical)
                        }
                    }
                    for x in midHi ..< hi where mask[x] > 0 {
                        blendPixel(x, mask[x] * vertical * shape.coverage(x) * PixelSpan.coverage(x, clip.left, clip.right))
                    }
                } else {
                    for x in lo ..< hi where mask[x] > 0 {
                        blendPixel(x, mask[x] * vertical * shape.coverage(x) * PixelSpan.coverage(x, clip.left, clip.right))
                    }
                }
            }
            return
        }

        let inner = vertical < 1 ? columns.lowerBound ..< columns.lowerBound : shape.solid.clamped(to: clipInside)
        for x in columns.lowerBound ..< inner.lowerBound {
            blendPixel(x, vertical * shape.coverage(x) * PixelSpan.coverage(x, clip.left, clip.right))
        }
        if isSolid {
            let p0 = packed[0]
            if let skip = skipInner, skip.lowerBound > inner.lowerBound || skip.upperBound < inner.upperBound {
                let leftEnd = min(inner.upperBound, max(inner.lowerBound, skip.lowerBound))
                let rightStart = max(leftEnd, min(inner.upperBound, skip.upperBound))
                UniqueGiftBackgroundRenderer.fillLine(&line, range: inner.lowerBound ..< leftEnd, value: p0)
                UniqueGiftBackgroundRenderer.fillLine(&line, range: rightStart ..< inner.upperBound, value: p0)
            } else if skipInner == nil {
                UniqueGiftBackgroundRenderer.fillLine(&line, range: inner, value: p0)
            }
        } else {
            fillGradientSpan(into: &line, range: inner, square: square)
        }
        for x in inner.upperBound ..< columns.upperBound {
            blendPixel(x, vertical * shape.coverage(x) * PixelSpan.coverage(x, clip.left, clip.right))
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

    @inline(__always)
    static func coverage(_ pixel: Int, _ start: CGFloat, _ end: CGFloat) -> Float {
        Float(max(0, min(end, CGFloat(pixel + 1)) - max(start, CGFloat(pixel))))
    }
}

private struct PlacedGlyph {
    let columns: Range<Int>
    let rows: Range<Int>
    private let alpha: Float
    private let rowResampling: GlyphResampling
    private let firstRow: Int
    private let rowActive: [Bool]
    private let samples: [Float]

    var isEmpty: Bool { samples.isEmpty }

    private static func buildHorizontal(_ data: GlyphMaskData, horizontal: GlyphResampling, minRow: Int, maxRow: Int) -> HorizontalGlyphCacheEntry {
        let yb0 = minRow >> 3
        let yb1 = maxRow >> 3
        let firstRow = yb0 << 3
        let rowEnd = min(data.height, (yb1 + 1) << 3)
        let rowCount = rowEnd - firstRow
        let columnCount = horizontal.pixels.count
        var active = [Bool](repeating: false, count: rowCount)
        var built = [Float](repeating: 0, count: rowCount * columnCount)
        let ybCount = data.yBlocks
        let gT8 = data.transposed8
        let hStarts = horizontal.starts, hOffsets = horizontal.offsets, hWeights = horizontal.weights
        let inv255 = SIMD8<Float>(repeating: 255)

        #if compiler(>=6.4) && _endian(little)
        if #available(macOS 26.0, *) {
            let src = gT8.span
            let wSpan = hWeights.span
            var dst = built.mutableSpan
            for yb in yb0 ... yb1 {
                let rMin = data.blockMinX[yb], rMax = data.blockMaxX[yb]
                guard rMin < rMax else { continue }
                let yOff = (yb - yb0) << 3
                let lanes = min(8, rowCount - yOff)
                var nzMask = SIMD8<Float>.zero
                for col in 0 ..< columnCount {
                    let off0 = hOffsets[col], off1 = hOffsets[col + 1]
                    guard off0 < off1 else { continue }
                    let s0 = hStarts[col]
                    let s1 = s0 + (off1 - off0)
                    guard s0 < rMax && s1 > rMin else { continue }
                    var sum = SIMD8<Float>.zero
                    var sx = s0
                    for wi in off0 ..< off1 {
                        sum += src[sx * ybCount + yb] * wSpan[wi]
                        sx += 1
                    }
                    if any(sum .!= .zero) {
                        let scaled = sum / inv255
                        nzMask = pointwiseMax(nzMask, scaled)
                        let baseRow = yOff * columnCount + col
                        if lanes == 8 {
                            dst[baseRow] = scaled[0]
                            dst[baseRow + columnCount] = scaled[1]
                            dst[baseRow + columnCount * 2] = scaled[2]
                            dst[baseRow + columnCount * 3] = scaled[3]
                            dst[baseRow + columnCount * 4] = scaled[4]
                            dst[baseRow + columnCount * 5] = scaled[5]
                            dst[baseRow + columnCount * 6] = scaled[6]
                            dst[baseRow + columnCount * 7] = scaled[7]
                        } else {
                            for k in 0 ..< lanes { dst[baseRow + columnCount * k] = scaled[k] }
                        }
                    }
                }
                for k in 0 ..< lanes {
                    if nzMask[k] > 0 { active[yOff + k] = true }
                }
            }
            return HorizontalGlyphCacheEntry(firstRow: firstRow, columnCount: columnCount, rowActive: active, samples: built)
        }
        #endif
        for yb in yb0 ... yb1 {
            let rMin = data.blockMinX[yb], rMax = data.blockMaxX[yb]
            guard rMin < rMax else { continue }
            let yOff = (yb - yb0) << 3
            let lanes = min(8, rowCount - yOff)
            var nzMask = SIMD8<Float>.zero
            for col in 0 ..< columnCount {
                let off0 = hOffsets[col], off1 = hOffsets[col + 1]
                guard off0 < off1 else { continue }
                let s0 = hStarts[col]
                let s1 = s0 + (off1 - off0)
                guard s0 < rMax && s1 > rMin else { continue }
                var sum = SIMD8<Float>.zero
                var sx = s0
                for wi in off0 ..< off1 {
                    sum += gT8[sx * ybCount + yb] * hWeights[wi]
                    sx += 1
                }
                if any(sum .!= .zero) {
                    let scaled = sum / inv255
                    nzMask = pointwiseMax(nzMask, scaled)
                    let baseRow = yOff * columnCount + col
                    if lanes == 8 {
                        built[baseRow] = scaled[0]
                        built[baseRow + columnCount] = scaled[1]
                        built[baseRow + columnCount * 2] = scaled[2]
                        built[baseRow + columnCount * 3] = scaled[3]
                        built[baseRow + columnCount * 4] = scaled[4]
                        built[baseRow + columnCount * 5] = scaled[5]
                        built[baseRow + columnCount * 6] = scaled[6]
                        built[baseRow + columnCount * 7] = scaled[7]
                    } else {
                        for k in 0 ..< lanes { built[baseRow + columnCount * k] = scaled[k] }
                    }
                }
            }
            for k in 0 ..< lanes {
                if nzMask[k] > 0 { active[yOff + k] = true }
            }
        }
        return HorizontalGlyphCacheEntry(firstRow: firstRow, columnCount: columnCount, rowActive: active, samples: built)
    }

    init(_ data: GlyphMaskData, frame: CGRect, alpha: CGFloat, canvas: RasterCanvas, cache: inout [HorizontalCacheKey: HorizontalGlyphCacheEntry]) {
        let vertical = GlyphResampling(from: frame.top, length: frame.size.height, count: data.height, limit: canvas.height)
        rowResampling = vertical
        rows = vertical.pixels
        self.alpha = Float(alpha)
        let horizPixels = (frame.left.isFinite && frame.size.width.isFinite && frame.size.width > 0 && data.width > 0 && canvas.width > 0)
            ? PixelSpan.covering(frame.left, frame.right, limit: canvas.width)
            : 0 ..< 0
        columns = horizPixels
        guard !rows.isEmpty, !columns.isEmpty, data.nonZeroMinY <= data.nonZeroMaxY else {
            firstRow = 0
            rowActive = []
            samples = []
            return
        }
        let quad = frame.left * 4
        let cacheable = frame.left >= 0 && frame.right <= CGFloat(canvas.width) && abs(frame.left) < 1e9 && quad == floor(quad)
        if cacheable {
            let key = HorizontalCacheKey(phaseBits: Double(frame.left - floor(frame.left)).bitPattern, widthBits: Double(frame.size.width).bitPattern)
            if let hit = cache[key], hit.columnCount == horizPixels.count {
                firstRow = hit.firstRow
                rowActive = hit.rowActive
                samples = hit.samples
                return
            }
            let horizontal = GlyphResampling(from: frame.left, length: frame.size.width, count: data.width, limit: canvas.width)
            let entry = Self.buildHorizontal(data, horizontal: horizontal, minRow: data.nonZeroMinY, maxRow: data.nonZeroMaxY)
            cache[key] = entry
            firstRow = entry.firstRow
            rowActive = entry.rowActive
            samples = entry.samples
            return
        }
        var minRow = data.height
        var maxRow = -1
        for i in 0 ..< vertical.starts.count {
            let off0 = vertical.offsets[i], off1 = vertical.offsets[i + 1]
            guard off0 < off1 else { continue }
            let start = vertical.starts[i]
            let end = start + (off1 - off0) - 1
            if start < minRow { minRow = start }
            if end > maxRow { maxRow = end }
        }
        minRow = max(minRow, data.nonZeroMinY)
        maxRow = min(maxRow, data.nonZeroMaxY)
        guard minRow <= maxRow else {
            firstRow = 0
            rowActive = []
            samples = []
            return
        }
        let horizontal = GlyphResampling(from: frame.left, length: frame.size.width, count: data.width, limit: canvas.width)
        let entry = Self.buildHorizontal(data, horizontal: horizontal, minRow: minRow, maxRow: maxRow)
        firstRow = entry.firstRow
        rowActive = entry.rowActive
        samples = entry.samples
    }

    @inline(__always)
    func hasActiveRow(_ row: Int) -> Bool {
        guard !samples.isEmpty, rows.contains(row) else { return false }
        let idx = row - rows.lowerBound
        let off0 = rowResampling.offsets[idx], off1 = rowResampling.offsets[idx + 1]
        guard off0 < off1 else { return false }
        let sy0 = rowResampling.starts[idx]
        let sy1 = sy0 + (off1 - off0)
        let lo = max(sy0, firstRow)
        let hi = min(sy1, firstRow + rowActive.count)
        guard lo < hi else { return false }
        for sy in lo ..< hi where rowActive[sy - firstRow] { return true }
        return false
    }

    func screen(onto mask: inout [Float], row: Int, clipLo: Int, clipHi: Int, scratch: inout [Float], overwrite: Bool) {
        guard !samples.isEmpty, rows.contains(row) else { return }
        let colLo = max(0, clipLo - columns.lowerBound)
        let colHi = min(columns.count, clipHi - columns.lowerBound)
        guard colLo < colHi else { return }
        let idx = row - rows.lowerBound
        let off0 = rowResampling.offsets[idx], off1 = rowResampling.offsets[idx + 1]
        guard off0 < off1 else { return }
        let sy0 = rowResampling.starts[idx]
        let sy1 = sy0 + (off1 - off0)
        let loY = max(sy0, firstRow)
        let hiY = min(sy1, firstRow + rowActive.count)
        guard loY < hiY else { return }
        let columnCount = columns.count
        let spanLen = colHi - colLo
        if scratch.count < spanLen { scratch = [Float](repeating: 0, count: spanLen) }
        let weights = rowResampling.weights
        let xBase = columns.lowerBound + colLo
        let a = alpha
        let a8 = SIMD8<Float>(repeating: a)
        let one8 = SIMD8<Float>(repeating: 1)
        var initialized = false

        #if compiler(>=6.4) && _endian(little)
        if #available(macOS 26.0, *) {
            let sSpan = samples.span
            var acc = scratch.mutableSpan
            for sy in loY ..< hiY where rowActive[sy - firstRow] {
                let w = weights[off0 + (sy - sy0)]
                guard w != 0 else { continue }
                let rowBase = (sy - firstRow) * columnCount + colLo
                let w8 = SIMD8<Float>(repeating: w)
                if !initialized {
                    var c = 0
                    while c + 8 <= spanLen {
                        let b = rowBase + c
                        let v = SIMD8<Float>(sSpan[b], sSpan[b + 1], sSpan[b + 2], sSpan[b + 3], sSpan[b + 4], sSpan[b + 5], sSpan[b + 6], sSpan[b + 7]) * w8
                        acc[c] = v[0]; acc[c + 1] = v[1]; acc[c + 2] = v[2]; acc[c + 3] = v[3]
                        acc[c + 4] = v[4]; acc[c + 5] = v[5]; acc[c + 6] = v[6]; acc[c + 7] = v[7]
                        c += 8
                    }
                    while c < spanLen { acc[c] = sSpan[rowBase + c] * w; c += 1 }
                    initialized = true
                } else {
                    var c = 0
                    while c + 8 <= spanLen {
                        let b = rowBase + c
                        let s = SIMD8<Float>(sSpan[b], sSpan[b + 1], sSpan[b + 2], sSpan[b + 3], sSpan[b + 4], sSpan[b + 5], sSpan[b + 6], sSpan[b + 7])
                        let ac = SIMD8<Float>(acc[c], acc[c + 1], acc[c + 2], acc[c + 3], acc[c + 4], acc[c + 5], acc[c + 6], acc[c + 7])
                        let v = ac + s * w8
                        acc[c] = v[0]; acc[c + 1] = v[1]; acc[c + 2] = v[2]; acc[c + 3] = v[3]
                        acc[c + 4] = v[4]; acc[c + 5] = v[5]; acc[c + 6] = v[6]; acc[c + 7] = v[7]
                        c += 8
                    }
                    while c < spanLen { acc[c] += sSpan[rowBase + c] * w; c += 1 }
                }
            }
            guard initialized else { return }
            var mSpan = mask.mutableSpan
            var c = 0
            if overwrite {
                while c + 8 <= spanLen {
                    let s = SIMD8<Float>(acc[c], acc[c + 1], acc[c + 2], acc[c + 3], acc[c + 4], acc[c + 5], acc[c + 6], acc[c + 7]) * a8
                    let x = xBase + c
                    mSpan[x] = s[0]; mSpan[x + 1] = s[1]; mSpan[x + 2] = s[2]; mSpan[x + 3] = s[3]
                    mSpan[x + 4] = s[4]; mSpan[x + 5] = s[5]; mSpan[x + 6] = s[6]; mSpan[x + 7] = s[7]
                    c += 8
                }
                while c < spanLen { mSpan[xBase + c] = acc[c] * a; c += 1 }
            } else {
                while c + 8 <= spanLen {
                    let s = SIMD8<Float>(acc[c], acc[c + 1], acc[c + 2], acc[c + 3], acc[c + 4], acc[c + 5], acc[c + 6], acc[c + 7])
                    let x = xBase + c
                    let m = SIMD8<Float>(mSpan[x], mSpan[x + 1], mSpan[x + 2], mSpan[x + 3], mSpan[x + 4], mSpan[x + 5], mSpan[x + 6], mSpan[x + 7])
                    let r = m + s * a8 * (one8 - m)
                    mSpan[x] = r[0]; mSpan[x + 1] = r[1]; mSpan[x + 2] = r[2]; mSpan[x + 3] = r[3]
                    mSpan[x + 4] = r[4]; mSpan[x + 5] = r[5]; mSpan[x + 6] = r[6]; mSpan[x + 7] = r[7]
                    c += 8
                }
                while c < spanLen {
                    let x = xBase + c
                    mSpan[x] += acc[c] * a * (1 - mSpan[x])
                    c += 1
                }
            }
            return
        }
        #endif
        for sy in loY ..< hiY where rowActive[sy - firstRow] {
            let w = weights[off0 + (sy - sy0)]
            guard w != 0 else { continue }
            let rowBase = (sy - firstRow) * columnCount + colLo
            let w8 = SIMD8<Float>(repeating: w)
            if !initialized {
                var c = 0
                while c + 8 <= spanLen {
                    let b = rowBase + c
                    let v = SIMD8<Float>(samples[b], samples[b + 1], samples[b + 2], samples[b + 3], samples[b + 4], samples[b + 5], samples[b + 6], samples[b + 7]) * w8
                    scratch[c] = v[0]; scratch[c + 1] = v[1]; scratch[c + 2] = v[2]; scratch[c + 3] = v[3]
                    scratch[c + 4] = v[4]; scratch[c + 5] = v[5]; scratch[c + 6] = v[6]; scratch[c + 7] = v[7]
                    c += 8
                }
                while c < spanLen { scratch[c] = samples[rowBase + c] * w; c += 1 }
                initialized = true
            } else {
                var c = 0
                while c + 8 <= spanLen {
                    let b = rowBase + c
                    let s = SIMD8<Float>(samples[b], samples[b + 1], samples[b + 2], samples[b + 3], samples[b + 4], samples[b + 5], samples[b + 6], samples[b + 7])
                    let ac = SIMD8<Float>(scratch[c], scratch[c + 1], scratch[c + 2], scratch[c + 3], scratch[c + 4], scratch[c + 5], scratch[c + 6], scratch[c + 7])
                    let v = ac + s * w8
                    scratch[c] = v[0]; scratch[c + 1] = v[1]; scratch[c + 2] = v[2]; scratch[c + 3] = v[3]
                    scratch[c + 4] = v[4]; scratch[c + 5] = v[5]; scratch[c + 6] = v[6]; scratch[c + 7] = v[7]
                    c += 8
                }
                while c < spanLen { scratch[c] += samples[rowBase + c] * w; c += 1 }
            }
        }
        guard initialized else { return }
        var c = 0
        if overwrite {
            while c + 8 <= spanLen {
                let s = SIMD8<Float>(scratch[c], scratch[c + 1], scratch[c + 2], scratch[c + 3], scratch[c + 4], scratch[c + 5], scratch[c + 6], scratch[c + 7]) * a8
                let x = xBase + c
                mask[x] = s[0]; mask[x + 1] = s[1]; mask[x + 2] = s[2]; mask[x + 3] = s[3]
                mask[x + 4] = s[4]; mask[x + 5] = s[5]; mask[x + 6] = s[6]; mask[x + 7] = s[7]
                c += 8
            }
            while c < spanLen { mask[xBase + c] = scratch[c] * a; c += 1 }
        } else {
            while c + 8 <= spanLen {
                let s = SIMD8<Float>(scratch[c], scratch[c + 1], scratch[c + 2], scratch[c + 3], scratch[c + 4], scratch[c + 5], scratch[c + 6], scratch[c + 7])
                let x = xBase + c
                let m = SIMD8<Float>(mask[x], mask[x + 1], mask[x + 2], mask[x + 3], mask[x + 4], mask[x + 5], mask[x + 6], mask[x + 7])
                let r = m + s * a8 * (one8 - m)
                mask[x] = r[0]; mask[x + 1] = r[1]; mask[x + 2] = r[2]; mask[x + 3] = r[3]
                mask[x + 4] = r[4]; mask[x + 5] = r[5]; mask[x + 6] = r[6]; mask[x + 7] = r[7]
                c += 8
            }
            while c < spanLen {
                let x = xBase + c
                mask[x] += scratch[c] * a * (1 - mask[x])
                c += 1
            }
        }
    }
}

private struct GlyphResampling {
    let pixels: Range<Int>
    let starts: [Int]
    let offsets: [Int]
    let weights: [Float]

    init(from start: CGFloat, length: CGFloat, count: Int, limit: Int) {
        guard start.isFinite, length.isFinite, length > 0, count > 0, limit > 0 else {
            pixels = 0 ..< 0
            starts = []
            offsets = [0]
            weights = []
            return
        }
        let ratio = CGFloat(count) / length, reach = max(1, ratio)
        let covered = PixelSpan.covering(start, start + length, limit: limit)
        pixels = covered
        let pixelCount = covered.count
        var sArr: [Int] = []
        var oArr: [Int] = []
        var wArr: [Float] = []
        sArr.reserveCapacity(pixelCount)
        oArr.reserveCapacity(pixelCount + 1)
        wArr.reserveCapacity(pixelCount * max(2, Int((reach * 2).rounded(.up)) + 1))
        oArr.append(0)
        for pixel in covered {
            let center = (CGFloat(pixel) + 0.5 - start) * ratio - 0.5
            let lower = Int((center - reach).rounded(.up))
            let upper = Int((center + reach).rounded(.down))
            guard lower <= upper else {
                sArr.append(0)
                oArr.append(wArr.count)
                continue
            }
            var total: CGFloat = 0
            for k in lower ... upper {
                total += reach - abs(CGFloat(k) - center)
            }
            guard total > 0 else {
                sArr.append(0)
                oArr.append(wArr.count)
                continue
            }
            let inLo = max(0, lower)
            let inHi = min(count - 1, upper)
            if inLo <= inHi {
                sArr.append(inLo)
                for k in inLo ... inHi {
                    wArr.append(Float((reach - abs(CGFloat(k) - center)) / total))
                }
            } else {
                sArr.append(0)
            }
            oArr.append(wArr.count)
        }
        starts = sArr
        offsets = oArr
        weights = wArr
    }
}
