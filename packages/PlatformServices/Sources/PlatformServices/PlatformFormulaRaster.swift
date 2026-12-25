import Foundation

extension PlatformFormulaDrawing {
    public func raster(scale: CGFloat, color: PlatformColor) -> PlatformImage? {
        let maximumDimension = 16_384, maximumPixels = 16 * 1024 * 1024, maximumMarks = 65_536
        guard let font = font as? OpenTypeFormulaFont, scale.isFinite, scale > 0,
              color.components.count == 4, color.components.allSatisfy({ (0...1).contains($0) }),
              let width = Int(exactly: ceil(size.width * scale)), let height = Int(exactly: ceil(size.height * scale)),
              (1...maximumDimension).contains(width), (1...maximumDimension).contains(height),
              width * height <= maximumPixels, marks.count <= maximumMarks else { return nil }
        var canvas = FormulaCanvas(width: width, height: height, scale: scale)
        do {
            for mark in marks { try canvas.draw(mark, font: font) }
        } catch { return nil }
        return PlatformImage(width: width, height: height, scale: scale, pixels: canvas.pixels(color))
    }
}

private struct FormulaCanvas {
    private enum Failure: Error { case invalid, tooComplex }

    private struct CrossingNode {
        var xWinding: Int32
        var next: Int32
    }

    private struct EdgeState {
        let widthFloat: CGFloat
        let heightFloat: CGFloat
        let widthSamples: Int
        let heightSamples: Int
        var nodeCount: Int
        var minActiveRow: Int
        var maxActiveRow: Int
        var remainingSteps: Int
    }

    private static let samplesPerAxis = 4
    private static let flatness: CGFloat = 0.125
    private static let maximumDepth = 14
    private let width: Int
    private let height: Int
    private let pixelCount: Int
    private let widthFloat: CGFloat
    private let heightFloat: CGFloat
    private let widthSamples: Int
    private let heightSamples: Int
    private let scale: CGFloat
    private var mask: [UInt16]
    private var minMaskBase: Int
    private var maxMaskBase = -1
    private var rowHead: [Int32]
    private var nodes: [CrossingNode]
    private var nodeCount = 0
    private var minActiveRow: Int
    private var maxActiveRow = 0
    private var scratch: [Int32] = []
    private var fontSteps = 0
    private var remainingSteps = 1 << 20
    private var remainingPixels = 1 << 26
    private var errorCode: UInt8 = 0

    init(width: Int, height: Int, scale: CGFloat) {
        self.width = width
        self.height = height
        let total = width * height
        self.pixelCount = total
        self.widthFloat = CGFloat(width)
        self.heightFloat = CGFloat(height)
        self.widthSamples = width * Self.samplesPerAxis
        self.heightSamples = height * Self.samplesPerAxis
        self.scale = scale
        mask = [UInt16](repeating: 0, count: (total &+ 3) & ~3)
        minMaskBase = total
        rowHead = [Int32](repeating: -1, count: height * Self.samplesPerAxis)
        nodes = [CrossingNode](repeating: CrossingNode(xWinding: 0, next: -1), count: 1024)
        minActiveRow = height * Self.samplesPerAxis
        scratch.reserveCapacity(16)
    }

    func pixels(_ color: PlatformColor) -> PlatformPixels {
        let totalBytes = pixelCount * 4
        let c = color.components
        if maxMaskBase < 0 || c[3] == 0 {
            return PlatformPixels(premultipliedRGBA: Data(count: totalBytes), colorSpace: color.space)
        }
        let c0 = c[0], c1 = c[1], c2 = c[2], c3 = c[3]
        var lut = [UInt32](repeating: 0, count: 17)
        for count in 1...16 {
            let alpha = CGFloat(count) * c3 * 255 / 16
            let r = UInt32(UInt8((c0 * alpha).rounded()))
            let g = UInt32(UInt8((c1 * alpha).rounded()))
            let b = UInt32(UInt8((c2 * alpha).rounded()))
            let a = UInt32(UInt8(alpha.rounded()))
            lut[count] = r | (g << 8) | (b << 16) | (a << 24)
        }
        let startIndex = minMaskBase, endIndex = maxMaskBase + width
        #if compiler(>=6.4) && _endian(little)
        if #available(macOS 26.0, *) {
            var data = Data(count: totalBytes)
            Self.writePixelsData(mask: mask, lut: lut, start: startIndex, end: endIndex, into: &data)
            return PlatformPixels(premultipliedRGBA: data, colorSpace: color.space)
        }
        #endif
        var bytes = [UInt8](repeating: 0, count: totalBytes)
        Self.writePixelsBytes(mask: mask, lut: lut, start: startIndex, end: endIndex, into: &bytes)
        return PlatformPixels(premultipliedRGBA: Data(bytes), colorSpace: color.space)
    }

    #if compiler(>=6.4) && _endian(little)
    @available(macOS 26.0, *)
    @inline(__always)
    private static func writeWord(_ w: UInt64, base: Int, lut: Span<UInt32>, into out32: inout MutableSpan<UInt32>) {
        let m0 = UInt16(truncatingIfNeeded: w)
        let m1 = UInt16(truncatingIfNeeded: w >> 16)
        let m2 = UInt16(truncatingIfNeeded: w >> 32)
        let m3 = UInt16(truncatingIfNeeded: w >> 48)
        if m0 != 0 { out32[base] = lut[m0.nonzeroBitCount] }
        if m1 != 0 { out32[base &+ 1] = lut[m1.nonzeroBitCount] }
        if m2 != 0 { out32[base &+ 2] = lut[m2.nonzeroBitCount] }
        if m3 != 0 { out32[base &+ 3] = lut[m3.nonzeroBitCount] }
    }

    @available(macOS 26.0, *)
    private static func writePixelsData(mask: [UInt16], lut: [UInt32], start: Int, end: Int, into data: inout Data) {
        let maskSpan = mask.span, lutSpan = lut.span
        var outSpan = data.mutableSpan
        let maskBytes = maskSpan.bytes
        guard outSpan.count & 3 == 0, maskBytes.byteCount & 7 == 0 else { return }
        var outBytes = outSpan.mutableBytes
        var out32 = MutableSpan<UInt32>(mutating: &outBytes)
        let mask64 = Span<UInt64>(viewing: maskBytes)
        var q = start >> 2
        let qEnd = (end &+ 3) >> 2, qLimit2 = qEnd &- 1
        while q < qLimit2 {
            let w0 = mask64[q], w1 = mask64[q &+ 1]
            if (w0 | w1) != 0 {
                if w0 != 0 { writeWord(w0, base: q << 2, lut: lutSpan, into: &out32) }
                if w1 != 0 { writeWord(w1, base: (q &+ 1) << 2, lut: lutSpan, into: &out32) }
            }
            q &+= 2
        }
        if q < qEnd {
            let w = mask64[q]
            if w != 0 { writeWord(w, base: q << 2, lut: lutSpan, into: &out32) }
        }
    }
    #endif

    #if compiler(>=6.2)
    @available(macOS 10.14.4, *)
    @inline(__always)
    private static func putPixel(_ index: Int, _ m: UInt16, lut: Span<UInt32>, into outSpan: inout MutableSpan<UInt8>) {
        let p = lut[m.nonzeroBitCount], o = index << 2
        outSpan[o] = UInt8(truncatingIfNeeded: p)
        outSpan[o &+ 1] = UInt8(truncatingIfNeeded: p >> 8)
        outSpan[o &+ 2] = UInt8(truncatingIfNeeded: p >> 16)
        outSpan[o &+ 3] = UInt8(truncatingIfNeeded: p >> 24)
    }
    #endif

    private static func writePixelsBytes(mask: [UInt16], lut: [UInt32], start: Int, end: Int, into bytes: inout [UInt8]) {
        #if compiler(>=6.2)
        if #available(macOS 10.14.4, *) {
            let maskSpan = mask.span, lutSpan = lut.span
            var outSpan = bytes.mutableSpan
            var i = start
            let limit4 = end &- 3
            while i < limit4 {
                let m0 = maskSpan[i], m1 = maskSpan[i &+ 1], m2 = maskSpan[i &+ 2], m3 = maskSpan[i &+ 3]
                if (m0 | m1 | m2 | m3) != 0 {
                    if m0 != 0 { putPixel(i, m0, lut: lutSpan, into: &outSpan) }
                    if m1 != 0 { putPixel(i &+ 1, m1, lut: lutSpan, into: &outSpan) }
                    if m2 != 0 { putPixel(i &+ 2, m2, lut: lutSpan, into: &outSpan) }
                    if m3 != 0 { putPixel(i &+ 3, m3, lut: lutSpan, into: &outSpan) }
                }
                i &+= 4
            }
            while i < end {
                let m = maskSpan[i]
                if m != 0 { putPixel(i, m, lut: lutSpan, into: &outSpan) }
                i &+= 1
            }
            return
        }
        #endif
        var i = start
        while i < end {
            let m = mask[i]
            if m != 0 {
                let p = lut[m.nonzeroBitCount], o = i << 2
                bytes[o] = UInt8(truncatingIfNeeded: p)
                bytes[o &+ 1] = UInt8(truncatingIfNeeded: p >> 8)
                bytes[o &+ 2] = UInt8(truncatingIfNeeded: p >> 16)
                bytes[o &+ 3] = UInt8(truncatingIfNeeded: p >> 24)
            }
            i &+= 1
        }
    }

    mutating func draw(_ mark: PlatformFormulaMark, font: OpenTypeFormulaFont) throws {
        switch mark {
        case let .glyphs(glyphs, offsets, size, stretch, at):
            guard glyphs.count == offsets.count, stretch.isFinite, stretch > 0 else { throw Failure.invalid }
            let unit = size / CGFloat(font.unitsPerEm)
            for index in 0..<glyphs.count {
                let offset = offsets[index]
                try paint(glyphs[index], font: font, originX: at.x + stretch * offset.x, originY: at.y + offset.y, unit: unit, stretch: stretch)
            }
        case let .text(text, size, at, origin):
            let unit = size / CGFloat(font.unitsPerEm)
            let baseX = origin.x + at.x, baseY = origin.y + at.y
            var advance = 0
            for scalar in text.unicodeScalars {
                let glyph = font.glyphIndex(for: scalar)
                guard let step = font.advance(of: glyph) else { throw Failure.invalid }
                try paint(glyph, font: font, originX: baseX + CGFloat(advance) * unit, originY: baseY, unit: unit, stretch: 1)
                advance += step
            }
        case let .line(from, to, thickness, round):
            let ax = from.x * scale, ay = heightFloat - from.y * scale
            let bx = to.x * scale, by = heightFloat - to.y * scale
            guard ax.isFinite, ay.isFinite, bx.isFinite, by.isFinite else { throw Failure.invalid }
            try stroke(ax, ay, bx, by, radius: thickness * scale / 2, round: round)
        }
    }

    private mutating func checkError() throws {
        if errorCode == 1 { throw Failure.invalid }
        if errorCode != 0 { throw Failure.tooComplex }
    }

    private mutating func resetActiveRows() {
        var r = minActiveRow
        while r < maxActiveRow { rowHead[r] = -1; r &+= 1 }
        nodeCount = 0; minActiveRow = heightSamples; maxActiveRow = 0
    }

    private mutating func paint(_ glyph: UInt16, font: OpenTypeFormulaFont, originX: CGFloat, originY: CGFloat, unit: CGFloat, stretch: CGFloat) throws {
        guard unit.isFinite, unit > 0, originX.isFinite, originY.isFinite,
              let outline = font.compiledOutline(of: glyph, steps: &fontSteps) else { throw Failure.invalid }
        let ops = outline.ops
        if ops.isEmpty {
            remainingSteps -= 1
            guard remainingSteps >= 0 else { throw Failure.tooComplex }
            return
        }
        let coords = outline.coords, ux = unit * stretch
        #if compiler(>=6.2)
        if #available(macOS 10.14.4, *) {
            while true {
                let savedSteps = remainingSteps
                var state = EdgeState(
                    widthFloat: widthFloat, heightFloat: heightFloat,
                    widthSamples: widthSamples, heightSamples: heightSamples,
                    nodeCount: nodeCount, minActiveRow: minActiveRow, maxActiveRow: maxActiveRow,
                    remainingSteps: remainingSteps
                )
                let err = Self.paintOutlineFastSpan(
                    ops: ops, coords: coords, originX: originX, originY: originY,
                    ux: ux, unit: unit, scale: scale,
                    rowHead: &rowHead, nodes: &nodes, state: &state
                )
                if err == 3 {
                    minActiveRow = state.minActiveRow; maxActiveRow = state.maxActiveRow
                    resetActiveRows()
                    remainingSteps = savedSteps
                    growNodesSelf(max(nodes.count << 1, state.nodeCount))
                    continue
                }
                nodeCount = state.nodeCount; minActiveRow = state.minActiveRow
                maxActiveRow = state.maxActiveRow; remainingSteps = state.remainingSteps
                if err != 0 { errorCode = err; try checkError() }
                if !fillActiveRows() { try checkError() }
                return
            }
        }
        #endif
        let h = heightFloat
        var firstX = CGFloat(0), firstY = CGFloat(0), curX = CGFloat(0), curY = CGFloat(0), ci = 0
        for op in ops {
            if op == FormulaOutline.line {
                let ex = (originX + ux * coords[ci]) * scale, ey = h - (originY + unit * coords[ci &+ 1]) * scale
                ci &+= 2
                guard ex.isFinite, ey.isFinite else { throw Failure.invalid }
                if !addEdgeArray(curX, curY, ex, ey) { try checkError() }
                curX = ex; curY = ey
            } else if op == FormulaOutline.curve {
                let bx = (originX + ux * coords[ci]) * scale, by = h - (originY + unit * coords[ci &+ 1]) * scale
                let cx = (originX + ux * coords[ci &+ 2]) * scale, cy = h - (originY + unit * coords[ci &+ 3]) * scale
                let ex = (originX + ux * coords[ci &+ 4]) * scale, ey = h - (originY + unit * coords[ci &+ 5]) * scale
                ci &+= 6
                guard bx.isFinite, by.isFinite, cx.isFinite, cy.isFinite, ex.isFinite, ey.isFinite else { throw Failure.invalid }
                if !subdivideCurveArray(curX, curY, bx, by, cx, cy, ex, ey, depth: 0) { try checkError() }
                curX = ex; curY = ey
            } else {
                if !addEdgeArray(curX, curY, firstX, firstY) { try checkError() }
                let px = (originX + ux * coords[ci]) * scale, py = h - (originY + unit * coords[ci &+ 1]) * scale
                ci &+= 2
                guard px.isFinite, py.isFinite else { throw Failure.invalid }
                firstX = px; firstY = py; curX = px; curY = py
            }
        }
        if !addEdgeArray(curX, curY, firstX, firstY) { try checkError() }
        if !fillActiveRows() { try checkError() }
    }

    #if compiler(>=6.2)
    @available(macOS 10.14.4, *)
    @inline(__always)
    private static func addEdgeFastSpan(
        _ ax: CGFloat, _ ay: CGFloat, _ bx: CGFloat, _ by: CGFloat,
        headSpan: inout MutableSpan<Int32>, nodeSpan: inout MutableSpan<CrossingNode>,
        state: inout EdgeState
    ) -> UInt8 {
        let up = ay < by
        let lowX = up ? ax : bx, lowY = up ? ay : by, highX = up ? bx : ax, highY = up ? by : ay
        let start = sampleCoord(lowY, limitFloat: state.heightFloat, limitSamples: state.heightSamples)
        let end = sampleCoord(highY, limitFloat: state.heightFloat, limitSamples: state.heightSamples)
        state.remainingSteps &-= 1 &+ end &- start
        guard state.remainingSteps >= 0 else { return 2 }
        guard start < end else { return 0 }
        let dx = highX - lowX, dy = highY - lowY
        guard dx.isFinite, dy.isFinite else { return 1 }
        let needed = state.nodeCount &+ (end &- start)
        if needed > nodeSpan.count { state.nodeCount = needed; return 3 }
        if start < state.minActiveRow { state.minActiveRow = start }
        if end > state.maxActiveRow { state.maxActiveRow = end }
        let dirBit: Int32 = up ? 1 : 0, wFloat = state.widthFloat, wSamples = state.widthSamples
        var idx = state.nodeCount
        if dx == 0 || (lowX <= 0 && highX <= 0) || (lowX >= wFloat && highX >= wFloat) {
            let packed = (Int32(sampleCoord(lowX, limitFloat: wFloat, limitSamples: wSamples)) << 1) | dirBit
            var row = start
            while row < end {
                let head = headSpan[row]
                headSpan[row] = Int32(idx)
                nodeSpan[idx] = CrossingNode(xWinding: packed, next: head)
                idx &+= 1; row &+= 1
            }
            state.nodeCount = idx
            return 0
        }
        var rowY = (CGFloat(start) + 0.5) * 0.25, row = start
        while row < end {
            let x = sampleCoord(lowX + ((rowY - lowY) / dy) * dx, limitFloat: wFloat, limitSamples: wSamples)
            let head = headSpan[row]
            headSpan[row] = Int32(idx)
            nodeSpan[idx] = CrossingNode(xWinding: (Int32(x) << 1) | dirBit, next: head)
            idx &+= 1; row &+= 1; rowY += 0.25
        }
        state.nodeCount = idx
        return 0
    }

    @available(macOS 10.14.4, *)
    private static func subdivideCurveFastSpan(
        _ ax: CGFloat, _ ay: CGFloat, _ bx: CGFloat, _ by: CGFloat,
        _ cx: CGFloat, _ cy: CGFloat, _ dx: CGFloat, _ dy: CGFloat,
        depth: Int, headSpan: inout MutableSpan<Int32>, nodeSpan: inout MutableSpan<CrossingNode>, state: inout EdgeState
    ) -> UInt8 {
        if abs(ax - 2 * bx + cx) <= Self.flatness, abs(ay - 2 * by + cy) <= Self.flatness,
           abs(bx - 2 * cx + dx) <= Self.flatness, abs(by - 2 * cy + dy) <= Self.flatness {
            return addEdgeFastSpan(ax, ay, dx, dy, headSpan: &headSpan, nodeSpan: &nodeSpan, state: &state)
        }
        guard depth < Self.maximumDepth else { return 2 }
        let abx = (ax + bx) * 0.5, aby = (ay + by) * 0.5
        let bcx = (bx + cx) * 0.5, bcy = (by + cy) * 0.5
        let cdx = (cx + dx) * 0.5, cdy = (cy + dy) * 0.5
        let lx = (abx + bcx) * 0.5, ly = (aby + bcy) * 0.5
        let rx = (bcx + cdx) * 0.5, ry = (bcy + cdy) * 0.5
        let mx = (lx + rx) * 0.5, my = (ly + ry) * 0.5
        let nextDepth = depth &+ 1
        let e1 = subdivideCurveFastSpan(ax, ay, abx, aby, lx, ly, mx, my, depth: nextDepth, headSpan: &headSpan, nodeSpan: &nodeSpan, state: &state)
        if e1 != 0 { return e1 }
        return subdivideCurveFastSpan(mx, my, rx, ry, cdx, cdy, dx, dy, depth: nextDepth, headSpan: &headSpan, nodeSpan: &nodeSpan, state: &state)
    }

    @available(macOS 10.14.4, *)
    private static func paintOutlineFastSpan(
        ops: [UInt8], coords: [CGFloat], originX: CGFloat, originY: CGFloat,
        ux: CGFloat, unit: CGFloat, scale: CGFloat,
        rowHead: inout [Int32], nodes: inout [CrossingNode], state: inout EdgeState
    ) -> UInt8 {
        let opsSpan = ops.span, coordsSpan = coords.span
        var headSpan = rowHead.mutableSpan, nodeSpan = nodes.mutableSpan
        let h = state.heightFloat, opCount = opsSpan.count
        var firstX = CGFloat(0), firstY = CGFloat(0), curX = CGFloat(0), curY = CGFloat(0), ci = 0, oi = 0
        while oi < opCount {
            let op = opsSpan[oi]; oi &+= 1
            if op == FormulaOutline.line {
                let ex = (originX + ux * coordsSpan[ci]) * scale, ey = h - (originY + unit * coordsSpan[ci &+ 1]) * scale
                ci &+= 2
                guard ex.isFinite, ey.isFinite else { return 1 }
                let err = addEdgeFastSpan(curX, curY, ex, ey, headSpan: &headSpan, nodeSpan: &nodeSpan, state: &state)
                if err != 0 { return err }
                curX = ex; curY = ey
            } else if op == FormulaOutline.curve {
                let bx = (originX + ux * coordsSpan[ci]) * scale, by = h - (originY + unit * coordsSpan[ci &+ 1]) * scale
                let cx = (originX + ux * coordsSpan[ci &+ 2]) * scale, cy = h - (originY + unit * coordsSpan[ci &+ 3]) * scale
                let ex = (originX + ux * coordsSpan[ci &+ 4]) * scale, ey = h - (originY + unit * coordsSpan[ci &+ 5]) * scale
                ci &+= 6
                guard bx.isFinite, by.isFinite, cx.isFinite, cy.isFinite, ex.isFinite, ey.isFinite else { return 1 }
                let err = subdivideCurveFastSpan(curX, curY, bx, by, cx, cy, ex, ey, depth: 0, headSpan: &headSpan, nodeSpan: &nodeSpan, state: &state)
                if err != 0 { return err }
                curX = ex; curY = ey
            } else {
                let err = addEdgeFastSpan(curX, curY, firstX, firstY, headSpan: &headSpan, nodeSpan: &nodeSpan, state: &state)
                if err != 0 { return err }
                let px = (originX + ux * coordsSpan[ci]) * scale, py = h - (originY + unit * coordsSpan[ci &+ 1]) * scale
                ci &+= 2
                guard px.isFinite, py.isFinite else { return 1 }
                firstX = px; firstY = py; curX = px; curY = py
            }
        }
        return addEdgeFastSpan(curX, curY, firstX, firstY, headSpan: &headSpan, nodeSpan: &nodeSpan, state: &state)
    }
    #endif

    private mutating func subdivideCurveArray(_ ax: CGFloat, _ ay: CGFloat, _ bx: CGFloat, _ by: CGFloat, _ cx: CGFloat, _ cy: CGFloat, _ dx: CGFloat, _ dy: CGFloat, depth: Int) -> Bool {
        if abs(ax - 2 * bx + cx) <= Self.flatness, abs(ay - 2 * by + cy) <= Self.flatness,
           abs(bx - 2 * cx + dx) <= Self.flatness, abs(by - 2 * cy + dy) <= Self.flatness {
            return addEdgeArray(ax, ay, dx, dy)
        }
        guard depth < Self.maximumDepth else { errorCode = 2; return false }
        let abx = (ax + bx) * 0.5, aby = (ay + by) * 0.5
        let bcx = (bx + cx) * 0.5, bcy = (by + cy) * 0.5
        let cdx = (cx + dx) * 0.5, cdy = (cy + dy) * 0.5
        let lx = (abx + bcx) * 0.5, ly = (aby + bcy) * 0.5
        let rx = (bcx + cdx) * 0.5, ry = (bcy + cdy) * 0.5
        let mx = (lx + rx) * 0.5, my = (ly + ry) * 0.5
        return subdivideCurveArray(ax, ay, abx, aby, lx, ly, mx, my, depth: depth &+ 1)
            && subdivideCurveArray(mx, my, rx, ry, cdx, cdy, dx, dy, depth: depth &+ 1)
    }

    private mutating func stroke(_ ax: CGFloat, _ ay: CGFloat, _ bx: CGFloat, _ by: CGFloat, radius: CGFloat, round: Bool) throws {
        let dx = bx - ax, dy = by - ay, length = hypot(dx, dy)
        guard radius.isFinite, radius >= 0, length.isFinite else { throw Failure.invalid }
        guard radius > 0 else { return }
        if length > 0 {
            if dy == 0, (ay - radius).isFinite, (ay + radius).isFinite, ((ay + radius) - (ay - radius)).isFinite {
                let startY = sampleY(ay - radius), endY = sampleY(ay + radius)
                remainingSteps -= 4 + 2 * (endY - startY)
                guard remainingSteps >= 0 else { throw Failure.tooComplex }
                if startY < endY {
                    let x0 = sampleX(min(ax, bx)), x1 = sampleX(max(ax, bx))
                    if x0 < x1 { for row in startY..<endY { try span(row, x0, x1) } }
                }
            } else {
                let x = -dy / length * radius, y = dx / length * radius
                let px = ax + x, py = ay + y, qx = bx + x, qy = by + y
                let rx = bx - x, ry = by - y, sx = ax - x, sy = ay - y
                if !addEdgeArray(px, py, qx, qy) || !addEdgeArray(qx, qy, rx, ry) || !addEdgeArray(rx, ry, sx, sy) || !addEdgeArray(sx, sy, px, py) || !fillActiveRows() {
                    try checkError()
                }
            }
        }
        if round {
            try cap(ax, ay, radius: radius)
            if ax != bx || ay != by { try cap(bx, by, radius: radius) }
        }
    }

    private mutating func cap(_ cx: CGFloat, _ cy: CGFloat, radius: CGFloat) throws {
        let start = sampleY(cy - radius), end = sampleY(cy + radius)
        remainingSteps -= end - start
        guard remainingSteps >= 0 else { throw Failure.tooComplex }
        var rowY = (CGFloat(start) + 0.5) * 0.25
        for row in start..<end {
            let y = (rowY - cy) / radius
            let dx = radius * sqrt(max(0, 1 - y * y))
            try span(row, sampleX(cx - dx), sampleX(cx + dx))
            rowY += 0.25
        }
    }

    @inline(__always)
    private static func sampleCoord(_ coordinate: CGFloat, limitFloat: CGFloat, limitSamples: Int) -> Int {
        if coordinate <= 0.125 { return 0 }
        if coordinate >= limitFloat { return limitSamples }
        let u = coordinate * 4 - 0.5
        let k = Int(u)
        return CGFloat(k) < u ? k &+ 1 : k
    }

    @inline(__always)
    private func sampleX(_ coordinate: CGFloat) -> Int { Self.sampleCoord(coordinate, limitFloat: widthFloat, limitSamples: widthSamples) }

    @inline(__always)
    private func sampleY(_ coordinate: CGFloat) -> Int { Self.sampleCoord(coordinate, limitFloat: heightFloat, limitSamples: heightSamples) }

    @inline(never)
    private mutating func growNodesSelf(_ needed: Int) {
        var nextCap = nodes.count << 1
        while nextCap < needed { nextCap <<= 1 }
        nodes.append(contentsOf: repeatElement(CrossingNode(xWinding: 0, next: -1), count: nextCap - nodes.count))
    }

    private mutating func addEdgeArray(_ ax: CGFloat, _ ay: CGFloat, _ bx: CGFloat, _ by: CGFloat) -> Bool {
        let up = ay < by
        let lowX = up ? ax : bx, lowY = up ? ay : by, highX = up ? bx : ax, highY = up ? by : ay
        let start = sampleY(lowY), end = sampleY(highY)
        remainingSteps &-= 1 &+ end &- start
        guard remainingSteps >= 0 else { errorCode = 2; return false }
        guard start < end else { return true }
        let dx = highX - lowX, dy = highY - lowY
        guard dx.isFinite, dy.isFinite else { errorCode = 1; return false }
        let needed = nodeCount &+ (end &- start)
        if needed > nodes.count { growNodesSelf(needed) }
        if start < minActiveRow { minActiveRow = start }
        if end > maxActiveRow { maxActiveRow = end }
        let dirBit: Int32 = up ? 1 : 0
        var idx = nodeCount, rowY = (CGFloat(start) + 0.5) * 0.25, row = start
        while row < end {
            let x = sampleX(lowX + ((rowY - lowY) / dy) * dx)
            let head = rowHead[row]
            rowHead[row] = Int32(idx)
            nodes[idx] = CrossingNode(xWinding: (Int32(x) << 1) | dirBit, next: head)
            idx &+= 1; row &+= 1; rowY += 0.25
        }
        nodeCount = idx
        return true
    }

    private mutating func fillActiveRows() -> Bool {
        guard minActiveRow < maxActiveRow else { nodeCount = 0; return true }
        let startRow = minActiveRow, endRow = maxActiveRow
        minActiveRow = heightSamples; maxActiveRow = 0
        defer { nodeCount = 0 }
        #if compiler(>=6.2)
        if #available(macOS 10.14.4, *) {
            let ok = Self.fillSpan(
                startRow: startRow, endRow: endRow, width: width,
                rowHead: &rowHead, nodes: nodes, mask: &mask, scratch: &scratch,
                remainingPixels: &remainingPixels, minMaskBase: &minMaskBase, maxMaskBase: &maxMaskBase
            )
            if !ok { errorCode = 2 }
            return ok
        }
        #endif
        let ok = Self.fillArray(
            startRow: startRow, endRow: endRow, width: width,
            rowHead: &rowHead, nodes: nodes, mask: &mask, scratch: &scratch,
            remainingPixels: &remainingPixels, minMaskBase: &minMaskBase, maxMaskBase: &maxMaskBase
        )
        if !ok { errorCode = 2 }
        return ok
    }

    @inline(__always)
    private static func sortCrossings(_ scratch: inout [Int32]) {
        let count = scratch.count
        if count <= 32 {
            var i = 1
            while i < count {
                let key = scratch[i], keyX = key >> 1
                var j = i &- 1
                while j >= 0 && (scratch[j] >> 1) > keyX { scratch[j &+ 1] = scratch[j]; j &-= 1 }
                scratch[j &+ 1] = key
                i &+= 1
            }
        } else {
            scratch.sort { ($0 >> 1) < ($1 >> 1) }
        }
    }

    #if compiler(>=6.2)
    @available(macOS 10.14.4, *)
    @inline(__always)
    private static func emitSpanDirect(
        mask: inout MutableSpan<UInt16>, width: Int, row: Int, start: Int, end: Int,
        remainingPixels: inout Int, minMaskBase: inout Int, maxMaskBase: inout Int
    ) -> Bool {
        guard start < end else { return true }
        let first = start >> 2, last = (end &- 1) >> 2, base = (row >> 2) * width
        remainingPixels &-= last &- first &+ 1
        guard remainingPixels >= 0 else { return false }
        if base < minMaskBase { minMaskBase = base }
        if base > maxMaskBase { maxMaskBase = base }
        let shift = (row & 3) << 2, lo = start & 3, hi = ((end &- 1) & 3) &+ 1
        if first == last {
            mask[base &+ first] |= UInt16(((1 << hi) &- (1 << lo)) << shift)
            return true
        }
        mask[base &+ first] |= UInt16((16 &- (1 << lo)) << shift)
        let full = UInt16(0xF << shift)
        var x = base &+ first &+ 1
        let endX = base &+ last
        while x < endX { mask[x] |= full; x &+= 1 }
        mask[endX] |= UInt16(((1 << hi) &- 1) << shift)
        return true
    }

    @available(macOS 10.14.4, *)
    private static func fillSpan(
        startRow: Int, endRow: Int, width: Int,
        rowHead: inout [Int32], nodes: [CrossingNode], mask: inout [UInt16], scratch: inout [Int32],
        remainingPixels: inout Int, minMaskBase: inout Int, maxMaskBase: inout Int
    ) -> Bool {
        var headSpan = rowHead.mutableSpan, maskSpan = mask.mutableSpan
        let nodeSpan = nodes.span
        var row = startRow
        while row < endRow {
            let head = headSpan[row]
            if head < 0 { row &+= 1; continue }
            headSpan[row] = -1
            let n0 = nodeSpan[Int(head)], i1 = n0.next
            if i1 < 0 { row &+= 1; continue }
            let n1 = nodeSpan[Int(i1)], i2 = n1.next
            if i2 < 0 {
                if ((n0.xWinding ^ n1.xWinding) & 1) != 0 {
                    let x0 = Int(n0.xWinding >> 1), x1 = Int(n1.xWinding >> 1)
                    let ok = x0 < x1
                        ? emitSpanDirect(mask: &maskSpan, width: width, row: row, start: x0, end: x1, remainingPixels: &remainingPixels, minMaskBase: &minMaskBase, maxMaskBase: &maxMaskBase)
                        : emitSpanDirect(mask: &maskSpan, width: width, row: row, start: x1, end: x0, remainingPixels: &remainingPixels, minMaskBase: &minMaskBase, maxMaskBase: &maxMaskBase)
                    if !ok { return false }
                }
                row &+= 1; continue
            }
            let n2 = nodeSpan[Int(i2)], i3 = n2.next
            if i3 >= 0 {
                let n3 = nodeSpan[Int(i3)]
                if n3.next < 0 {
                    var a = n0.xWinding, b = n1.xWinding, c = n2.xWinding, d = n3.xWinding
                    if (a >> 1) > (b >> 1) { swap(&a, &b) }
                    if (c >> 1) > (d >> 1) { swap(&c, &d) }
                    if (a >> 1) > (c >> 1) { swap(&a, &c) }
                    if (b >> 1) > (d >> 1) { swap(&b, &d) }
                    if (b >> 1) > (c >> 1) { swap(&b, &c) }
                    var winding = (a & 1) != 0 ? 1 : -1, spanStart = Int(a >> 1)
                    let xb = Int(b >> 1); winding &+= (b & 1) != 0 ? 1 : -1
                    if winding == 0 && !emitSpanDirect(mask: &maskSpan, width: width, row: row, start: spanStart, end: xb, remainingPixels: &remainingPixels, minMaskBase: &minMaskBase, maxMaskBase: &maxMaskBase) { return false }
                    let xc = Int(c >> 1); if winding == 0 { spanStart = xc }; winding &+= (c & 1) != 0 ? 1 : -1
                    if winding == 0 && !emitSpanDirect(mask: &maskSpan, width: width, row: row, start: spanStart, end: xc, remainingPixels: &remainingPixels, minMaskBase: &minMaskBase, maxMaskBase: &maxMaskBase) { return false }
                    let xd = Int(d >> 1); if winding == 0 { spanStart = xd }; winding &+= (d & 1) != 0 ? 1 : -1
                    if winding == 0 && !emitSpanDirect(mask: &maskSpan, width: width, row: row, start: spanStart, end: xd, remainingPixels: &remainingPixels, minMaskBase: &minMaskBase, maxMaskBase: &maxMaskBase) { return false }
                    row &+= 1; continue
                }
            }
            scratch.append(n0.xWinding); scratch.append(n1.xWinding); scratch.append(n2.xWinding)
            var cur = i3
            while cur >= 0 { let node = nodeSpan[Int(cur)]; scratch.append(node.xWinding); cur = node.next }
            sortCrossings(&scratch)
            var winding = 0, spanStart = 0
            for item in scratch {
                let x = Int(item >> 1)
                if winding == 0 { spanStart = x }
                winding &+= (item & 1) != 0 ? 1 : -1
                if winding == 0 && !emitSpanDirect(mask: &maskSpan, width: width, row: row, start: spanStart, end: x, remainingPixels: &remainingPixels, minMaskBase: &minMaskBase, maxMaskBase: &maxMaskBase) {
                    scratch.removeAll(keepingCapacity: true)
                    return false
                }
            }
            scratch.removeAll(keepingCapacity: true)
            row &+= 1
        }
        return true
    }
    #endif

    @inline(__always)
    private static func emitSpanArray(
        mask: inout [UInt16], width: Int, row: Int, start: Int, end: Int,
        remainingPixels: inout Int, minMaskBase: inout Int, maxMaskBase: inout Int
    ) -> Bool {
        guard start < end else { return true }
        let first = start >> 2, last = (end &- 1) >> 2, base = (row >> 2) * width
        remainingPixels &-= last &- first &+ 1
        guard remainingPixels >= 0 else { return false }
        if base < minMaskBase { minMaskBase = base }
        if base > maxMaskBase { maxMaskBase = base }
        let shift = (row & 3) << 2, lo = start & 3, hi = ((end &- 1) & 3) &+ 1
        if first == last {
            mask[base &+ first] |= UInt16(((1 << hi) &- (1 << lo)) << shift)
            return true
        }
        mask[base &+ first] |= UInt16((16 &- (1 << lo)) << shift)
        let full = UInt16(0xF << shift)
        var x = base &+ first &+ 1
        let endX = base &+ last
        while x < endX { mask[x] |= full; x &+= 1 }
        mask[endX] |= UInt16(((1 << hi) &- 1) << shift)
        return true
    }

    private static func fillArray(
        startRow: Int, endRow: Int, width: Int,
        rowHead: inout [Int32], nodes: [CrossingNode], mask: inout [UInt16], scratch: inout [Int32],
        remainingPixels: inout Int, minMaskBase: inout Int, maxMaskBase: inout Int
    ) -> Bool {
        var row = startRow
        while row < endRow {
            let head = rowHead[row]
            if head < 0 { row &+= 1; continue }
            rowHead[row] = -1
            var cur = head
            while cur >= 0 { let node = nodes[Int(cur)]; scratch.append(node.xWinding); cur = node.next }
            sortCrossings(&scratch)
            var winding = 0, spanStart = 0
            for item in scratch {
                let x = Int(item >> 1)
                if winding == 0 { spanStart = x }
                winding &+= (item & 1) != 0 ? 1 : -1
                if winding == 0 && !emitSpanArray(mask: &mask, width: width, row: row, start: spanStart, end: x, remainingPixels: &remainingPixels, minMaskBase: &minMaskBase, maxMaskBase: &maxMaskBase) {
                    scratch.removeAll(keepingCapacity: true)
                    return false
                }
            }
            scratch.removeAll(keepingCapacity: true)
            row &+= 1
        }
        return true
    }

    @inline(__always)
    private mutating func span(_ row: Int, _ start: Int, _ end: Int) throws {
        if !Self.emitSpanArray(mask: &mask, width: width, row: row, start: start, end: end, remainingPixels: &remainingPixels, minMaskBase: &minMaskBase, maxMaskBase: &maxMaskBase) {
            throw Failure.tooComplex
        }
    }
}
