struct QRCodeGrid {
    private static let pixelsPerModule = 4.0
    private static let minimumTiming = 0.55
    private static let minimumAlignmentEdges = 13
    private static let alignmentEdges: [(Double, Double)] = [(0.5, 0.0), (1.5, -1), (1.5, 0), (1.5, 1), (-0.5, 0), (-1.5, -1), (-1.5, 0), (-1.5, 1)]

    let version: QRCodeVersion
    private let picture: QRCodePicture
    private let isLight: Bool
    private let modules: QRCodeProjection
    private let places: QRCodeProjection
    private var shifts: [QRCodePoint] = []

    private var size: Int { version.size }

    init?(_ corners: QRCodeCorners, in levels: [QRCodePicture]) {
        let p0 = corners.first, p1 = corners.right, p2 = corners.below
        let module = min(p0.module, min(p1.module, p2.module)), isLight = p0.isLight
        guard let picture = levels.last(where: { $0.scale * Self.pixelsPerModule <= module }) ?? levels.first else { return nil }
        let across = p1.center - p0.center, down = p2.center - p0.center
        let width = (across.x * across.x + across.y * across.y).squareRoot()
        let height = (down.x * down.x + down.y * down.y).squareRoot()
        let acrossUnit = across / width, downUnit = down / height
        guard let rx0 = Ring(p0, along: acrossUnit, beside: downUnit, in: picture),
              let rx1 = Ring(p1, along: acrossUnit, beside: downUnit, in: picture) else { return nil }
        let columns = width / (rx0.module * rx1.module).squareRoot()
        guard columns >= 10, columns <= 200 else { return nil }
        guard let ry0 = Ring(p0, along: downUnit, beside: acrossUnit, in: picture),
              let ry2 = Ring(p2, along: downUnit, beside: acrossUnit, in: picture) else { return nil }
        let rows = height / (ry0.module * ry2.module).squareRoot()
        guard rows >= 10, rows <= 200, max(columns, rows) < 1.4 * min(columns, rows) else { return nil }
        guard let ry1 = Ring(p1, along: downUnit, beside: acrossUnit, in: picture),
              let rx2 = Ring(p2, along: acrossUnit, beside: downUnit, in: picture) else { return nil }

        let totalLines = rx0.edges.count + rx1.edges.count + rx2.edges.count + ry0.edges.count + ry1.edges.count + ry2.edges.count
        var lines: [QRCodeLine] = []
        lines.reserveCapacity(totalLines)

        let estimate = ((columns + rows) / 2 - 10) / 4, nearest = Int(estimate.rounded()), reach = 1 + nearest / 16
        var numbers: [Int] = []
        numbers.reserveCapacity(reach * 2 + 1)
        for num in (nearest - reach)...(nearest + reach) { numbers.append(num) }
        numbers.sort { abs(Double($0) - estimate) < abs(Double($1) - estimate) }

        var bestGrid: QRCodeGrid?
        var bestTiming = -Double.infinity
        for number in numbers {
            guard let version = QRCodeVersion(number) else { continue }
            let near = 3.5, far = Double(version.size) - near
            lines.removeAll(keepingCapacity: true)
            for e in rx0.edges { lines.append(QRCodeLine(place: e.place, isAcross: true, position: near + e.offset)) }
            for e in rx1.edges { lines.append(QRCodeLine(place: e.place, isAcross: true, position: far + e.offset)) }
            for e in rx2.edges { lines.append(QRCodeLine(place: e.place, isAcross: true, position: near + e.offset)) }
            for e in ry0.edges { lines.append(QRCodeLine(place: e.place, isAcross: false, position: near + e.offset)) }
            for e in ry1.edges { lines.append(QRCodeLine(place: e.place, isAcross: false, position: near + e.offset)) }
            for e in ry2.edges { lines.append(QRCodeLine(place: e.place, isAcross: false, position: far + e.offset)) }
            guard let candidate = QRCodeGrid(version, lines, picture, isLight) else { continue }
            let score = candidate.timing()
            if score > bestTiming {
                bestTiming = score
                bestGrid = candidate
            }
        }
        guard var best = bestGrid, bestTiming >= Self.minimumTiming else { return nil }
        best.align()
        self = best
    }

    private init?(_ version: QRCodeVersion, _ lines: [QRCodeLine], _ picture: QRCodePicture, _ isLight: Bool) {
        guard let modules = QRCodeProjection(modulesFrom: lines, size: version.size) else { return nil }
        let places = modules.inverse
        let s = Double(version.size)
        let d0 = places.depth(QRCodePoint(0, 0)), d1 = places.depth(QRCodePoint(s, 0))
        let d2 = places.depth(QRCodePoint(0, s)), d3 = places.depth(QRCodePoint(s, s))
        guard (d0 > 0 && d1 > 0 && d2 > 0 && d3 > 0) || (d0 < 0 && d1 < 0 && d2 < 0 && d3 < 0) else { return nil }
        (self.version, self.picture, self.isLight, self.modules, self.places) = (version, picture, isLight, modules, places)
    }

    func corner(_ x: Double, _ y: Double) -> QRCodePoint {
        let module = QRCodePoint(x, y) * Double(size)
        return places(module + shift(at: module))
    }

    func contains(_ place: QRCodePoint) -> Bool {
        let module = modules(place)
        return module.x > 0 && module.y > 0 && module.x < Double(size) && module.y < Double(size)
    }

    @inline(__always)
    private func value(_ x: Double, _ y: Double) -> Double { picture.value(places(QRCodePoint(x, y))) }

    private func timing() -> Double {
        let count = size - 14, denom = Double(count - 2), lightBit = isLight ? 0 : 1
        @inline(__always)
        func measure(isAcross: Bool) -> Double {
            var v0 = isAcross ? value(7.5, 6.5) : value(6.5, 7.5)
            var v1 = isAcross ? value(8.5, 6.5) : value(6.5, 8.5)
            var right = 0, i = 1
            let limit = count - 1
            while i < limit {
                let p = Double(7 + i + 1) + 0.5
                let v2 = isAcross ? value(p, 6.5) : value(6.5, p)
                let around = (v0 + v2) / 2
                if (i & 1) == lightBit {
                    if v1 < around { right &+= 1 }
                } else {
                    if v1 > around { right &+= 1 }
                }
                v0 = v1; v1 = v2
                i &+= 1
            }
            return Double(right) / denom
        }
        let s0 = measure(isAcross: true), s1 = measure(isAcross: false)
        return (s0 + s1) / 4 + max(s0, s1) / 2
    }

    private mutating func align() {
        let centers = version.centers, count = centers.count
        guard count > 0 else { return }
        shifts.reserveCapacity(count * count)
        var valuesBuf = [Double](repeating: 0, count: 17 * 17)
        for row in 0..<count {
            let y = centers[row]
            for col in 0..<count {
                let x = centers[col], index = row * count + col
                if version.isCorner(x, y) { shifts.append(.zero); continue }
                let center = QRCodePoint(Double(x) + 0.5, Double(y) + 0.5)
                let left = col > 0 ? shifts[index &- 1] : nil
                let above = row > 0 ? shifts[index &- count] : nil
                let near = left ?? above ?? .zero
                let start = (near + (above ?? near)) / 2
                shifts.append(alignmentShift(at: center, from: start, values: &valuesBuf) ?? start)
            }
        }
    }

    private func alignmentShift(at center: QRCodePoint, from start: QRCodePoint, values: inout [Double]) -> QRCodePoint? {
        let reach = 4, side = 17, corner = center + start - 4.0
        for sy in 0..<side {
            let py = corner.y + Double(sy) / 2, base = sy * side
            for sx in 0..<side {
                values[base &+ sx] = picture.value(places(QRCodePoint(corner.x + Double(sx) / 2, py)))
            }
        }
        var bestScore = 6.0, bestShift = start
        let sign = isLight ? -1.0 : 1.0
        for y in 0...8 {
            let rM2 = y * side, rM1 = (y &+ 2) * side, r0 = (y &+ 4) * side, rP1 = (y &+ 6) * side, rP2 = (y &+ 8) * side
            let dyPen = abs(y &- reach)
            for x in 0...8 {
                let xM2 = x, xM1 = x &+ 2, x0 = x &+ 4, xP1 = x &+ 6, xP2 = x &+ 8
                let light = values[rM1 &+ xM1] + values[rM1 &+ x0] + values[rM1 &+ xP1]
                    + values[r0 &+ xM1] + values[r0 &+ xP1]
                    + values[rP1 &+ xM1] + values[rP1 &+ x0] + values[rP1 &+ xP1]
                let dark = values[rM2 &+ xM2] + values[rM2 &+ xM1] + values[rM2 &+ x0] + values[rM2 &+ xP1] + values[rM2 &+ xP2]
                    + values[rM1 &+ xM2] + values[rM1 &+ xP2]
                    + values[r0 &+ xM2] + values[r0 &+ x0] + values[r0 &+ xP2]
                    + values[rP1 &+ xM2] + values[rP1 &+ xP2]
                    + values[rP2 &+ xM2] + values[rP2 &+ xM1] + values[rP2 &+ x0] + values[rP2 &+ xP1] + values[rP2 &+ xP2]
                let score = (light / 8 - dark / 17) * sign - Double(abs(x &- reach) &+ dyPen) / 2
                if score > bestScore {
                    bestScore = score
                    bestShift = start + QRCodePoint(Double(x &- reach), Double(y &- reach)) / 2
                }
            }
        }
        let middle = center + bestShift
        var offsets = QRCodePoint.zero, count = 0
        for axisIdx in 0..<2 {
            let axis = axisIdx == 0 ? QRCodePoint(1, 0) : QRCodePoint(0, 1)
            let beside = axisIdx == 0 ? QRCodePoint(0, 1) : QRCodePoint(1, 0)
            var foundSum = 0.0, foundCount = 0
            for (distance, sideOff) in Self.alignmentEdges {
                let place = middle + axis * distance + beside * sideOff
                if let offset = edgeOffset(place, axis, isRising: distance == 0.5 || distance == -1.5) {
                    foundSum += offset
                    foundCount &+= 1
                }
            }
            count &+= foundCount
            if foundCount > 0 { offsets += axis * (foundSum / Double(foundCount)) }
        }
        return count >= Self.minimumAlignmentEdges ? bestShift + offsets : nil
    }

    @inline(__always)
    private func edgeOffset(_ middle: QRCodePoint, _ axis: QRCodePoint, isRising: Bool) -> Double? {
        let v0 = picture.value(places(middle + axis * -0.5))
        let v4 = picture.value(places(middle + axis * 0.5))
        let rise = v4 - v0
        guard (isRising != isLight ? rise : -rise) > 4 else { return nil }
        let target = (v0 + v4) / 2
        let v1 = picture.value(places(middle + axis * -0.25))
        if (v0 < target) != (v1 < target) { return (-2.0 + (target - v0) / (v1 - v0)) / 4 }
        let v2 = picture.value(places(middle))
        if (v1 < target) != (v2 < target) { return (-1.0 + (target - v1) / (v2 - v1)) / 4 }
        let v3 = picture.value(places(middle + axis * 0.25))
        if (v2 < target) != (v3 < target) { return ((target - v2) / (v3 - v2)) / 4 }
        if (v3 < target) != (v4 < target) { return (1.0 + (target - v3) / (v4 - v3)) / 4 }
        return nil
    }

    @inline(__always)
    private func shift(at module: QRCodePoint) -> QRCodePoint {
        let centers = version.centers, count = centers.count
        guard count > 0 else { return .zero }
        var col = count &- 1, i = 1
        while i < count &- 1 {
            if Double(centers[i]) > module.x { col = i; break }
            i &+= 1
        }
        let across = (module.x - 0.5 - Double(centers[col &- 1])) / Double(centers[col] &- centers[col &- 1])
        var row = count &- 1
        i = 1
        while i < count &- 1 {
            if Double(centers[i]) > module.y { row = i; break }
            i &+= 1
        }
        let down = (module.y - 0.5 - Double(centers[row &- 1])) / Double(centers[row] &- centers[row &- 1])
        let upper = shifts[(row &- 1) * count &+ col &- 1] * (1 - across) + shifts[(row &- 1) * count &+ col] * across
        let lower = shifts[row * count &+ col &- 1] * (1 - across) + shifts[row * count &+ col] * across
        return upper * (1 - down) + lower * down
    }

    func message() -> (QRCodeMessage, isMirrored: Bool)? {
        func decode(_ values: [UInt8]) -> (QRCodeMessage, Bool)? {
            let thresholds = QRCodePicture.thresholds(values, width: size), columns = (size &+ 3) >> 2
            var isDark = [Bool](repeating: false, count: size * size)
            for y in 0..<size {
                let rowBase = y * size, threshRow = (y >> 2) * columns
                for x in 0..<size {
                    isDark[rowBase &+ x] = (values[rowBase &+ x] < thresholds[threshRow &+ (x >> 2)]) != isLight
                }
            }
            if let message = version.message(in: isDark, transposed: false) { return (message, false) }
            return version.message(in: isDark, transposed: true).map { ($0, true) }
        }
        let values = samples()
        return decode(values) ?? decode(sharpened(values))
    }

    private func samples() -> [UInt8] {
        let s = size, centers = version.centers, cCount = centers.count
        var result = [UInt8](repeating: 0, count: s * s)
        let pic = picture
        let exact = pic.exactInvScale, scale = pic.scale, invScale = pic.invScale
        let plx = exact ? places.x * invScale : places.x
        let ply = exact ? places.y * invScale : places.y
        let plw = places.w
        @inline(__always)
        func sampleAt(_ mx: Double, _ my: Double) -> Double {
            let d = plw.x * mx + plw.y * my + plw.z
            let rawX = (plx.x * mx + plx.y * my + plx.z) / d
            let rawY = (ply.x * mx + ply.y * my + ply.z) / d
            return pic.valueScaled((exact ? rawX : rawX / scale) - 0.5, (exact ? rawY : rawY / scale) - 0.5)
        }
        for y in 0..<s {
            let dy = Double(y), rowBase = y * s
            var row = cCount &- 1, down = 0.0
            if cCount > 0 {
                var ri = 1
                while ri < cCount &- 1 {
                    if centers[ri] > y { row = ri; break }
                    ri &+= 1
                }
                down = (dy - Double(centers[row &- 1])) / Double(centers[row] &- centers[row &- 1])
            }
            let invDown = 1 - down
            let uRow = (row &- 1) * cCount, lRow = row * cCount
            var col = 1
            var cPrev = cCount > 0 ? Double(centers[0]) : 0.0
            var cSpan = cCount > 1 ? Double(centers[1] &- centers[0]) : 1.0
            var u0 = cCount > 1 ? shifts[uRow] : .zero, u1 = cCount > 1 ? shifts[uRow &+ 1] : .zero
            var l0 = cCount > 1 ? shifts[lRow] : .zero, l1 = cCount > 1 ? shifts[lRow &+ 1] : .zero
            for x in 0..<s {
                var sx = Double(x), sy = dy
                if cCount > 0 {
                    if col < cCount &- 1 && centers[col] <= x {
                        repeat { col &+= 1 } while col < cCount &- 1 && centers[col] <= x
                        cPrev = Double(centers[col &- 1])
                        cSpan = Double(centers[col] &- centers[col &- 1])
                        u0 = shifts[uRow &+ col &- 1]; u1 = shifts[uRow &+ col]
                        l0 = shifts[lRow &+ col &- 1]; l1 = shifts[lRow &+ col]
                    }
                    let across = (sx - cPrev) / cSpan, invAcross = 1 - across
                    let upper = u0 * invAcross + u1 * across
                    let lower = l0 * invAcross + l1 * across
                    let sh = upper * invDown + lower * down
                    sx += sh.x; sy += sh.y
                }
                let v0 = sampleAt(sx + 0.5, sy + 0.5)
                let v1 = sampleAt(sx + 0.3, sy + 0.5)
                let v2 = sampleAt(sx + 0.7, sy + 0.5)
                let v3 = sampleAt(sx + 0.5, sy + 0.3)
                let v4 = sampleAt(sx + 0.5, sy + 0.7)
                result[rowBase &+ x] = UInt8((v0 + v1 + v2 + v3 + v4) / 5)
            }
        }
        return result
    }

    private func sharpened(_ samples: [UInt8]) -> [UInt8] {
        let n = samples.count
        guard n > 0 else { return [] }
        var seen = [Int32](repeating: 0, count: n)
        var low = Int32.max, high = Int32.min
        for i in 0..<n {
            let v = Int32(samples[i]) << 4
            seen[i] = v
            if v < low { low = v }
            if v > high { high = v }
        }
        var result = seen, blurred = seen, tmp = [Int32](repeating: 0, count: n)
        for _ in 0..<8 {
            for i in 0..<n { blurred[i] = result[i] }
            QRCodePicture.spreadInt32(&blurred, tmp: &tmp, width: size, rows: size, center: 2)
            for i in 0..<n {
                let v = result[i] &+ seen[i] &- (blurred[i] >> 4)
                result[i] = v < low ? low : (v > high ? high : v)
            }
        }
        var out = [UInt8](repeating: 0, count: n)
        for i in 0..<n { out[i] = UInt8(truncatingIfNeeded: result[i] >> 4) }
        return out
    }
}

private struct Ring {
    let edges: [(place: QRCodePoint, offset: Double)]
    let module: Double

    init?(_ pattern: QRCodeFinderPattern, along axis: QRCodePoint, beside side: QRCodePoint, in picture: QRCodePicture) {
        let step = axis * (pattern.module / 4)
        var edges: [(QRCodePoint, Double)] = []
        edges.reserveCapacity(18)
        var moduleSum = 0.0, moduleCount = 0
        for oi in 0..<3 {
            let offset = oi == 0 ? -0.7 : (oi == 1 ? 0.0 : 0.7)
            let start = pattern.center + side * (offset * pattern.module)
            guard let after = picture.edges(from: start, by: step, isLight: pattern.isLight),
                  let before = picture.edges(from: start, by: -step, isLight: pattern.isLight),
                  let runs = QRCodeRuns((-before.2, -before.1, -before.0, after.0, after.1, after.2)) else { continue }
            moduleSum += runs.module * pattern.module / 4
            moduleCount &+= 1
            edges.append((start + step * -before.2, -3.5))
            edges.append((start + step * -before.1, -2.5))
            edges.append((start + step * -before.0, -1.5))
            edges.append((start + step * after.0, 1.5))
            edges.append((start + step * after.1, 2.5))
            edges.append((start + step * after.2, 3.5))
        }
        guard moduleCount > 0 else { return nil }
        (self.edges, module) = (edges, moduleSum / Double(moduleCount))
    }
}

extension QRCodePicture {
    fileprivate func edges(from start: QRCodePoint, by step: QRCodePoint, isLight: Bool) -> (Double, Double, Double)? {
        let g = gray, offs = offsets, t = thresholds
        let w = width, h = height, cols = columns, maxX = self.maxX, maxY = self.maxY
        let exact = exactInvScale, sc = scale, invSc = invScale
        let limX = Double(w), limY = Double(h)
        let sx0 = exact ? start.x * invSc : start.x / sc
        let sy0 = exact ? start.y * invSc : start.y / sc
        @inline(__always)
        func diffAt(_ sx: Double, _ sy: Double) -> Double {
            let ix = min(max(0, Int(sx)), w &- 1), iy = min(max(0, Int(sy)), h &- 1)
            let px = sx - 0.5, py = sy - 0.5
            let x = px > 0 ? (px < maxX ? px : maxX) : 0
            let y = py > 0 ? (py < maxY ? py : maxY) : 0
            let left = Int(x), top = Int(y)
            let right = left &+ 1 < w ? left &+ 1 : w &- 1
            let bottom = top &+ 1 < h ? top &+ 1 : h &- 1
            let across = x - Double(left), along = y - Double(top), invAcross = 1 - across
            let topRow = offs[top], bottomRow = offs[bottom]
            let sTop = Double(g[topRow &+ left]) * invAcross + Double(g[topRow &+ right]) * across
            let sBot = Double(g[bottomRow &+ left]) * invAcross + Double(g[bottomRow &+ right]) * across
            return sTop * (1 - along) + sBot * along - Double(t[(iy >> 3) * cols &+ (ix >> 3)])
        }
        var previous = diffAt(sx0, sy0), count = 0
        var f0 = 0.0, f1 = 0.0, f2 = 0.0
        guard (previous < 0) != isLight else { return nil }
        let dsx = exact ? step.x * invSc : step.x, dsy = exact ? step.y * invSc : step.y
        var index = 1
        while index <= 40 {
            let di = Double(index)
            let sx: Double, sy: Double
            if exact {
                sx = sx0 + dsx * di; sy = sy0 + dsy * di
            } else {
                sx = (start.x + dsx * di) / sc; sy = (start.y + dsy * di) / sc
            }
            if sx < 0 || sy < 0 || sx >= limX || sy >= limY {
                return count == 2 ? (f1, f2, di - 0.5) : nil
            }
            let next = diffAt(sx, sy)
            if (next < 0) != (previous < 0) {
                let ap = abs(previous), an = abs(next)
                f0 = f1; f1 = f2; f2 = Double(index &- 1) + ap / max(1e-9, ap + an)
                count &+= 1
                if count == 3 { return (f0, f1, f2) }
            }
            previous = next
            index &+= 1
        }
        return nil
    }
}
