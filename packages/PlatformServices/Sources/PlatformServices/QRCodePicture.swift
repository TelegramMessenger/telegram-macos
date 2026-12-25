import Foundation

typealias QRCodePoint = SIMD2<Double>

struct QRCodePicture {
    private static let maximumPixels = 16 << 20
    private static let minimumSide = 21
    private static let minimumContrast: Int64 = 160

    let width: Int
    let scale: Double
    let invScale: Double
    let exactInvScale: Bool
    let maxX: Double
    let maxY: Double
    let gray: [UInt8], offsets: [Int]
    var height: Int { offsets.count }
    var columns: Int { (width + 7) >> 3 }
    private(set) var thresholds: [UInt8] = []

    private init(width: Int, scale: Double, gray: [UInt8], offsets: [Int]) {
        self.width = width
        self.scale = scale
        self.invScale = 1.0 / scale
        let scaleInt = Int(scale)
        self.exactInvScale = Double(scaleInt) == scale && scaleInt > 0 && (scaleInt & (scaleInt - 1)) == 0
        self.maxX = Double(width - 1)
        self.maxY = Double(offsets.count - 1)
        self.gray = gray
        self.offsets = offsets
    }

    static func levels(of image: PlatformImage) -> [QRCodePicture] {
        let row = image.width.multipliedReportingOverflow(by: 4), size = row.partialValue.multipliedReportingOverflow(by: image.height)
        guard min(image.width, image.height) >= minimumSide, !row.overflow, !size.overflow,
              let pixels = image.pixels?.premultipliedRGBA, pixels.count == size.partialValue else { return [] }
        var step = 1
        while (image.width / step) * (image.height / step) > maximumPixels { step += 1 }
        let width = image.width / step, height = image.height / step, rowBytes = row.partialValue, stride = step * rowBytes
        guard min(width, height) >= minimumSide else { return [] }
        var level = Self.firstLevel(pixels: pixels, width: width, height: height, rowBytes: rowBytes, stride: stride, step: step)
        var levels: [QRCodePicture] = []
        while true {
            let half = level.halved()
            level.thresholds = thresholds(half.gray, width: half.width, offsets: half.offsets)
            levels.append(level)
            if min(level.width, level.height) < 2 * minimumSide { return levels }
            level = half
        }
    }

    private static func firstLevel(pixels: Data, width: Int, height: Int, rowBytes: Int, stride: Int, step: Int) -> QRCodePicture {
        #if compiler(>=6.4) && _endian(little)
        if #available(macOS 26.0, *) {
            return firstLevelSpan(pixels: pixels, width: width, height: height, rowBytes: rowBytes, stride: stride, step: step)
        }
        #endif
        return firstLevelFallback(pixels: pixels, width: width, height: height, rowBytes: rowBytes, stride: stride, step: step)
    }

    #if compiler(>=6.4) && _endian(little)
    @available(macOS 26.0, *)
    @inline(__always)
    private static func luma(_ p: UInt32) -> UInt32 {
        let color = (p & 0xFF) &* 77 &+ ((p &>> 8) & 0xFF) &* 150 &+ ((p &>> 16) & 0xFF) &* 29
        let val = (color &>> 8) &+ 255 &- (p &>> 24)
        return val > 255 ? 255 : val
    }

    @available(macOS 26.0, *)
    private static func firstLevelSpan(pixels: Data, width: Int, height: Int, rowBytes: Int, stride: Int, step: Int) -> QRCodePicture {
        let base = pixels.startIndex
        let srcBytes = pixels.span
        let rawBytes = srcBytes.bytes
        let pixels32 = Span<UInt32>(viewing: rawBytes)
        let rowPixels = rowBytes >> 2
        var offsets = [Int](repeating: 0, count: height)
        let strideWords = stride >> 2
        var y = 1
        while y < height {
            let aWord = y * strideWords, bWord = (y &- 1) * strideWords
            var same = false
            if pixels32[aWord] == pixels32[bWord] && pixels32[aWord &+ strideWords &- 1] == pixels32[bWord &+ strideWords &- 1] {
                let aOff = base &+ y * stride, bOff = aOff &- stride
                same = pixels[aOff ..< aOff &+ stride] == pixels[bOff ..< aOff]
            }
            offsets[y] = offsets[y &- 1] &+ (same ? 0 : width)
            y &+= 1
        }
        var gray = [UInt8](repeating: 0, count: offsets[height &- 1] &+ width)
        var dst = gray.mutableSpan
        if step == 1 {
            let limit4 = width &- 3
            for y in 0..<height where y == 0 || offsets[y] != offsets[y &- 1] {
                let srcRow = y * rowPixels, dstRow = offsets[y]
                var x = 0
                while x < limit4 {
                    let p0 = pixels32[srcRow &+ x], p1 = pixels32[srcRow &+ x &+ 1]
                    let p2 = pixels32[srcRow &+ x &+ 2], p3 = pixels32[srcRow &+ x &+ 3]
                    if ((p0 & p1 & p2 & p3) & 0xFF00_0000) == 0xFF00_0000 {
                        dst[dstRow &+ x] = UInt8(truncatingIfNeeded: ((p0 & 0xFF) &* 77 &+ ((p0 &>> 8) & 0xFF) &* 150 &+ ((p0 &>> 16) & 0xFF) &* 29) &>> 8)
                        dst[dstRow &+ x &+ 1] = UInt8(truncatingIfNeeded: ((p1 & 0xFF) &* 77 &+ ((p1 &>> 8) & 0xFF) &* 150 &+ ((p1 &>> 16) & 0xFF) &* 29) &>> 8)
                        dst[dstRow &+ x &+ 2] = UInt8(truncatingIfNeeded: ((p2 & 0xFF) &* 77 &+ ((p2 &>> 8) & 0xFF) &* 150 &+ ((p2 &>> 16) & 0xFF) &* 29) &>> 8)
                        dst[dstRow &+ x &+ 3] = UInt8(truncatingIfNeeded: ((p3 & 0xFF) &* 77 &+ ((p3 &>> 8) & 0xFF) &* 150 &+ ((p3 &>> 16) & 0xFF) &* 29) &>> 8)
                    } else {
                        dst[dstRow &+ x] = UInt8(truncatingIfNeeded: luma(p0))
                        dst[dstRow &+ x &+ 1] = UInt8(truncatingIfNeeded: luma(p1))
                        dst[dstRow &+ x &+ 2] = UInt8(truncatingIfNeeded: luma(p2))
                        dst[dstRow &+ x &+ 3] = UInt8(truncatingIfNeeded: luma(p3))
                    }
                    x &+= 4
                }
                while x < width {
                    dst[dstRow &+ x] = UInt8(truncatingIfNeeded: luma(pixels32[srcRow &+ x]))
                    x &+= 1
                }
            }
        } else if step == 2 {
            for y in 0..<height where y == 0 || offsets[y] != offsets[y &- 1] {
                let row0 = (y << 1) * rowPixels, row1 = row0 &+ rowPixels, dstRow = offsets[y]
                var x = 0
                while x < width {
                    let sx = x << 1
                    let v = luma(pixels32[row0 &+ sx]) &+ luma(pixels32[row0 &+ sx &+ 1]) &+ luma(pixels32[row1 &+ sx]) &+ luma(pixels32[row1 &+ sx &+ 1])
                    dst[dstRow &+ x] = UInt8(truncatingIfNeeded: v &>> 2)
                    x &+= 1
                }
            }
        } else {
            var sums = [Int](repeating: 0, count: width)
            let denom = step * step
            for y in 0..<height where y == 0 || offsets[y] != offsets[y &- 1] {
                for x in 0..<width { sums[x] = 0 }
                let baseRow = y * step * rowPixels
                for part in 0..<step {
                    let srcRow = baseRow &+ part * rowPixels
                    for x in 0..<width {
                        var acc = 0, sx = x * step
                        let sxEnd = sx &+ step
                        while sx < sxEnd {
                            acc &+= Int(luma(pixels32[srcRow &+ sx]))
                            sx &+= 1
                        }
                        sums[x] &+= acc
                    }
                }
                let dstRow = offsets[y]
                for x in 0..<width { dst[dstRow &+ x] = UInt8(sums[x] / denom) }
            }
        }
        return QRCodePicture(width: width, scale: Double(step), gray: gray, offsets: offsets)
    }
    #endif

    private static func firstLevelFallback(pixels: Data, width: Int, height: Int, rowBytes: Int, stride: Int, step: Int) -> QRCodePicture {
        let base = pixels.startIndex
        func block(_ y: Int) -> Data { pixels[base + y * stride ..< base + (y + 1) * stride] }
        var offsets = [Int](repeating: 0, count: height)
        for y in 1..<height { offsets[y] = offsets[y - 1] + (block(y) == block(y - 1) ? 0 : width) }
        var gray = [UInt8](repeating: 0, count: offsets[height - 1] + width)
        var sums = [Int](repeating: 0, count: step > 1 ? width : 0)
        for y in 0..<height where y == 0 || offsets[y] != offsets[y - 1] {
            let offset = offsets[y]
            if step > 1 { for x in 0..<width { sums[x] = 0 } }
            for part in 0..<step {
                let start = base + y * stride + part * rowBytes
                let line = [UInt8](pixels[start ..< start + width * step * 4])
                for x in 0..<(width * step) {
                    let o = x << 2
                    let color = Int(line[o]) &* 77 &+ Int(line[o &+ 1]) &* 150 &+ Int(line[o &+ 2]) &* 29
                    let value = min(255, (color >> 8) &+ 255 &- Int(line[o &+ 3]))
                    if step == 1 { gray[offset &+ x] = UInt8(truncatingIfNeeded: value) } else { sums[x / step] &+= value }
                }
            }
            if step > 1 {
                let denom = step * step
                for x in 0..<width { gray[offset &+ x] = UInt8(sums[x] / denom) }
            }
        }
        return QRCodePicture(width: width, scale: Double(step), gray: gray, offsets: offsets)
    }

    private func halved() -> QRCodePicture {
        let columns = (width &+ 1) >> 1, rows = (height &+ 1) >> 1, lastRow = height &- 1
        var nextOffsets = [Int](repeating: 0, count: rows)
        for y in 1..<rows {
            let bottom = offsets[min(y * 2 + 1, lastRow)]
            nextOffsets[y] = nextOffsets[y &- 1] &+ (bottom == offsets[y * 2 &- 2] ? 0 : columns)
        }
        var result = [UInt8](repeating: 0, count: nextOffsets[rows &- 1] &+ columns)
        let pairs = width >> 1, pairs4 = pairs &- 3, hasOdd = (width & 1) != 0
        let g = gray, offs = offsets
        for y in 0..<rows where y == 0 || nextOffsets[y] != nextOffsets[y &- 1] {
            let top = offs[y * 2], bottom = offs[min(y * 2 + 1, lastRow)], start = nextOffsets[y]
            var x = 0
            while x < pairs4 {
                let l0 = x << 1
                let s0 = Int(g[top &+ l0]) &+ Int(g[top &+ l0 &+ 1]) &+ Int(g[bottom &+ l0]) &+ Int(g[bottom &+ l0 &+ 1])
                let s1 = Int(g[top &+ l0 &+ 2]) &+ Int(g[top &+ l0 &+ 3]) &+ Int(g[bottom &+ l0 &+ 2]) &+ Int(g[bottom &+ l0 &+ 3])
                let s2 = Int(g[top &+ l0 &+ 4]) &+ Int(g[top &+ l0 &+ 5]) &+ Int(g[bottom &+ l0 &+ 4]) &+ Int(g[bottom &+ l0 &+ 5])
                let s3 = Int(g[top &+ l0 &+ 6]) &+ Int(g[top &+ l0 &+ 7]) &+ Int(g[bottom &+ l0 &+ 6]) &+ Int(g[bottom &+ l0 &+ 7])
                result[start &+ x] = UInt8(truncatingIfNeeded: (s0 &+ 2) >> 2)
                result[start &+ x &+ 1] = UInt8(truncatingIfNeeded: (s1 &+ 2) >> 2)
                result[start &+ x &+ 2] = UInt8(truncatingIfNeeded: (s2 &+ 2) >> 2)
                result[start &+ x &+ 3] = UInt8(truncatingIfNeeded: (s3 &+ 2) >> 2)
                x &+= 4
            }
            while x < pairs {
                let l = x << 1
                let s = Int(g[top &+ l]) &+ Int(g[top &+ l &+ 1]) &+ Int(g[bottom &+ l]) &+ Int(g[bottom &+ l &+ 1])
                result[start &+ x] = UInt8(truncatingIfNeeded: (s &+ 2) >> 2)
                x &+= 1
            }
            if hasOdd {
                let l = width &- 1
                result[start &+ pairs] = UInt8(truncatingIfNeeded: (((Int(g[top &+ l]) &+ Int(g[bottom &+ l])) << 1) &+ 2) >> 2)
            }
        }
        return QRCodePicture(width: columns, scale: scale * 2, gray: result, offsets: nextOffsets)
    }

    @inline(__always)
    private static func addEdge(_ a: Int32, _ b: Int32, w: inout Int32, s: inout Int32) {
        let diff = a &- b
        let sign = diff >> 31
        let d = (diff ^ sign) &- sign
        let weight = d & ((2 &- d) >> 31)
        w &+= weight
        s &+= weight &* (a &+ b)
    }

    static func thresholds(_ gray: [UInt8], width: Int, offsets: [Int]? = nil) -> [UInt8] {
        let height = offsets?.count ?? gray.count / width, columns = (width &+ 3) >> 2, rows = (height &+ 3) >> 2
        let cellCount = columns * rows
        var contrasts = [Int64](repeating: 0, count: cellCount)
        var copies: Int32 = 0
        let lastY = height &- 1, fullBlocks = width >> 2, lastX = width &- 1
        for y in 0..<height {
            copies &+= 1
            let first: Int, below: Int
            if let offsets {
                first = offsets[y]; below = offsets[y < lastY ? y &+ 1 : lastY]
            } else {
                first = y * width; below = (y < lastY ? y &+ 1 : lastY) * width
            }
            if y & 3 != 3, y < lastY, first == below { continue }
            let row = (y >> 2) * columns
            if first == below {
                var bx = 0
                while bx < fullBlocks {
                    let x0 = bx << 2
                    let v0 = Int32(gray[first &+ x0]), v1 = Int32(gray[first &+ x0 &+ 1])
                    let v2 = Int32(gray[first &+ x0 &+ 2]), v3 = Int32(gray[first &+ x0 &+ 3])
                    let v4 = x0 &+ 4 < width ? Int32(gray[first &+ x0 &+ 4]) : v3
                    var wa: Int32 = 0, sa: Int32 = 0
                    addEdge(v0, v1, w: &wa, s: &sa)
                    addEdge(v1, v2, w: &wa, s: &sa)
                    addEdge(v2, v3, w: &wa, s: &sa)
                    addEdge(v3, v4, w: &wa, s: &sa)
                    if wa != 0 {
                        contrasts[row &+ bx] &+= (Int64(wa &* copies) << 32) &+ Int64(sa &* copies)
                    }
                    bx &+= 1
                }
                var x = fullBlocks << 2
                if x < width {
                    var wa: Int32 = 0, sa: Int32 = 0
                    while x < width {
                        let v = Int32(gray[first &+ x])
                        let r = x < lastX ? Int32(gray[first &+ x &+ 1]) : v
                        addEdge(v, r, w: &wa, s: &sa)
                        x &+= 1
                    }
                    if wa != 0 {
                        contrasts[row &+ fullBlocks] &+= (Int64(wa &* copies) << 32) &+ Int64(sa &* copies)
                    }
                }
            } else {
                var bx = 0
                while bx < fullBlocks {
                    let x0 = bx << 2
                    let v0 = Int32(gray[first &+ x0]), v1 = Int32(gray[first &+ x0 &+ 1])
                    let v2 = Int32(gray[first &+ x0 &+ 2]), v3 = Int32(gray[first &+ x0 &+ 3])
                    let v4 = x0 &+ 4 < width ? Int32(gray[first &+ x0 &+ 4]) : v3
                    var hW: Int32 = 0, hS: Int32 = 0
                    addEdge(v0, v1, w: &hW, s: &hS)
                    addEdge(v1, v2, w: &hW, s: &hS)
                    addEdge(v2, v3, w: &hW, s: &hS)
                    addEdge(v3, v4, w: &hW, s: &hS)
                    let b0 = Int32(gray[below &+ x0]), b1 = Int32(gray[below &+ x0 &+ 1])
                    let b2 = Int32(gray[below &+ x0 &+ 2]), b3 = Int32(gray[below &+ x0 &+ 3])
                    var vW: Int32 = 0, vS: Int32 = 0
                    addEdge(v0, b0, w: &vW, s: &vS)
                    addEdge(v1, b1, w: &vW, s: &vS)
                    addEdge(v2, b2, w: &vW, s: &vS)
                    addEdge(v3, b3, w: &vW, s: &vS)
                    let tw = hW &* copies &+ vW
                    if tw != 0 {
                        contrasts[row &+ bx] &+= (Int64(tw) << 32) &+ Int64(hS &* copies &+ vS)
                    }
                    bx &+= 1
                }
                var x = fullBlocks << 2
                if x < width {
                    var hW: Int32 = 0, hS: Int32 = 0, vW: Int32 = 0, vS: Int32 = 0
                    while x < width {
                        let v = Int32(gray[first &+ x])
                        let r = x < lastX ? Int32(gray[first &+ x &+ 1]) : v
                        let b = Int32(gray[below &+ x])
                        addEdge(v, r, w: &hW, s: &hS)
                        addEdge(v, b, w: &vW, s: &vS)
                        x &+= 1
                    }
                    let tw = hW &* copies &+ vW
                    if tw != 0 {
                        contrasts[row &+ fullBlocks] &+= (Int64(tw) << 32) &+ Int64(hS &* copies &+ vS)
                    }
                }
            }
            copies = 0
        }
        var tmp = [Int64](repeating: 0, count: cellCount)
        spreadInt64(&contrasts, tmp: &tmp, width: columns, rows: rows, center: 1)
        var out = [UInt8](repeating: 0, count: cellCount)
        var i = 0
        while i < cellCount {
            let c = contrasts[i]
            let w = c >> 32
            if w >= minimumContrast {
                let s = c & 0xFFFF_FFFF
                let v = (s / w &+ 1) >> 1
                out[i] = UInt8(truncatingIfNeeded: v > 255 ? 255 : v)
            }
            i &+= 1
        }
        return out
    }

    static func spreadInt64(_ values: inout [Int64], tmp: inout [Int64], width: Int, rows: Int, center: Int64) {
        let count = width * rows
        guard count > 0 else { return }
        if width == 1 {
            let mul = center &+ 2
            var r = 0
            while r < rows { tmp[r] = values[r] &* mul; r &+= 1 }
        } else {
            let edgeMul = center &+ 1, last = width &- 1
            var base = 0
            while base < count {
                tmp[base] = values[base] &* edgeMul &+ values[base &+ 1]
                var x = 1
                while x < last {
                    tmp[base &+ x] = values[base &+ x &- 1] &+ center &* values[base &+ x] &+ values[base &+ x &+ 1]
                    x &+= 1
                }
                tmp[base &+ last] = values[base &+ last &- 1] &+ values[base &+ last] &* edgeMul
                base &+= width
            }
        }
        if rows == 1 {
            let mul = center &+ 2
            var i = 0
            while i < width { values[i] = tmp[i] &* mul; i &+= 1 }
        } else {
            let edgeMul = center &+ 1
            var i = 0
            while i < width { values[i] = tmp[i] &* edgeMul &+ tmp[i &+ width]; i &+= 1 }
            let midEnd = count &- width
            while i < midEnd {
                values[i] = tmp[i &- width] &+ center &* tmp[i] &+ tmp[i &+ width]
                i &+= 1
            }
            while i < count {
                values[i] = tmp[i &- width] &+ tmp[i] &* edgeMul
                i &+= 1
            }
        }
    }

    static func spreadInt32(_ values: inout [Int32], tmp: inout [Int32], width: Int, rows: Int, center: Int32) {
        let count = width * rows
        guard count > 0 else { return }
        if width == 1 {
            let mul = center &+ 2
            var r = 0
            while r < rows { tmp[r] = values[r] &* mul; r &+= 1 }
        } else {
            let edgeMul = center &+ 1, last = width &- 1
            var base = 0
            while base < count {
                tmp[base] = values[base] &* edgeMul &+ values[base &+ 1]
                var x = 1
                while x < last {
                    tmp[base &+ x] = values[base &+ x &- 1] &+ center &* values[base &+ x] &+ values[base &+ x &+ 1]
                    x &+= 1
                }
                tmp[base &+ last] = values[base &+ last &- 1] &+ values[base &+ last] &* edgeMul
                base &+= width
            }
        }
        if rows == 1 {
            let mul = center &+ 2
            var i = 0
            while i < width { values[i] = tmp[i] &* mul; i &+= 1 }
        } else {
            let edgeMul = center &+ 1
            var i = 0
            while i < width { values[i] = tmp[i] &* edgeMul &+ tmp[i &+ width]; i &+= 1 }
            let midEnd = count &- width
            while i < midEnd {
                values[i] = tmp[i &- width] &+ center &* tmp[i] &+ tmp[i &+ width]
                i &+= 1
            }
            while i < count {
                values[i] = tmp[i &- width] &+ tmp[i] &* edgeMul
                i &+= 1
            }
        }
    }

    static func spread(_ values: [Int64], width: Int, center: Int64 = 1) -> [Int64] {
        let count = values.count
        guard count > 0, width > 0 else { return values }
        var result = values
        var tmp = [Int64](repeating: 0, count: count)
        spreadInt64(&result, tmp: &tmp, width: width, rows: count / width, center: center)
        return result
    }

    @inline(__always)
    func difference(_ x: Int, _ y: Int) -> Int { Int(gray[offsets[y] &+ x]) &- Int(thresholds[(y >> 3) * columns &+ (x >> 3)]) }

    @inline(__always)
    func difference(_ place: QRCodePoint) -> Double {
        let sx = exactInvScale ? place.x * invScale : place.x / scale
        let sy = exactInvScale ? place.y * invScale : place.y / scale
        let x = min(max(0, Int(sx)), width &- 1), y = min(max(0, Int(sy)), height &- 1)
        return valueScaled(sx - 0.5, sy - 0.5) - Double(thresholds[(y >> 3) * columns &+ (x >> 3)])
    }

    @inline(__always)
    func value(_ place: QRCodePoint) -> Double {
        let sx = (exactInvScale ? place.x * invScale : place.x / scale) - 0.5
        let sy = (exactInvScale ? place.y * invScale : place.y / scale) - 0.5
        return valueScaled(sx, sy)
    }

    @inline(__always)
    func valueScaled(_ px: Double, _ py: Double) -> Double {
        let x = px > 0 ? (px < maxX ? px : maxX) : 0
        let y = py > 0 ? (py < maxY ? py : maxY) : 0
        let left = Int(x), top = Int(y)
        let right = left &+ 1 < width ? left &+ 1 : width &- 1
        let bottom = top &+ 1 < height ? top &+ 1 : height &- 1
        let across = x - Double(left), along = y - Double(top), invAcross = 1 - across
        let topRow = offsets[top], bottomRow = offsets[bottom]
        let sTop = Double(gray[topRow &+ left]) * invAcross + Double(gray[topRow &+ right]) * across
        let sBot = Double(gray[bottomRow &+ left]) * invAcross + Double(gray[bottomRow &+ right]) * across
        return sTop * (1 - along) + sBot * along
    }
}
