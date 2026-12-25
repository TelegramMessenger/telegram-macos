struct QRCodeFinderPattern {
    let center: QRCodePoint
    let module: Double
    let isLight: Bool
    let deviation: Double

    @inline(__always)
    func isSame(as other: QRCodeFinderPattern) -> Bool {
        let offset = center - other.center, near = min(module, other.module) * 1.5
        return isLight == other.isLight && abs(offset.x) < near && abs(offset.y) < near && max(module, other.module) < 2 * min(module, other.module)
    }
}

struct QRCodeRuns {
    let module: Double
    let middle: Double
    let deviation: Double

    @inline(__always)
    init?(_ edges: (Double, Double, Double, Double, Double, Double)) {
        let (a, b, c, d, e, f) = edges, module = (e - a + f - b) / 12
        guard module > 0.8, d - c > module * 1.8 else { return nil }
        let narrow = max(abs(c - a - module * 2), abs(f - d - module * 2))
        guard narrow < module * 0.6 else { return nil }
        let wide = max(abs(e - c - module * 4), abs(d - b - module * 4))
        guard wide < module * 0.8, min(b - a, c - b, e - d, f - e) > module * 0.15 else { return nil }
        (self.module, middle, deviation) = (module, (a + b + c + d + e + f) / 6, (narrow + wide) / module)
    }
}

extension QRCodePicture {
    private static let maximumPatterns = 256
    private static let maximumFinds = 1 << 16
    private static let rowStep = 2

    static func finderPatterns(in levels: [QRCodePicture]) -> [QRCodeFinderPattern] {
        var result: [QRCodeFinderPattern] = []
        for level in levels {
            for pattern in level.finderPatterns() where !result.contains(where: pattern.isSame) { result.append(pattern) }
        }
        return Array(result.sorted { $0.deviation < $1.deviation }.prefix(maximumPatterns))
    }

    @inline(never)
    private func checkAndAdd(
        _ a: Double, _ b: Double, _ c: Double, _ d: Double, _ e: Double, _ f: Double,
        row: Int, isLight: Bool, ownerRows: Int, found: inout [QRCodeFinderPattern], owners: inout [Int]
    ) {
        guard found.count < Self.maximumFinds, let runs = QRCodeRuns((a, b, c, d, e, f)) else { return }
        add(runs, row: row, isLight: isLight, ownerRows: ownerRows, to: &found, &owners)
    }

    private func finderPatterns() -> [QRCodeFinderPattern] {
        var found: [QRCodeFinderPattern] = [], owners = [Int](repeating: -1, count: thresholds.count)
        let ownerRows = owners.count / columns
        let g = gray, t = thresholds, offs = offsets
        let cols = columns, w = width, fullCols = w >> 3
        var y = Self.rowStep / 2
        while y < height {
            var e0 = 0.0, e1 = 0.0, e2 = 0.0, e3 = 0.0, e4 = 0.0, e5 = 0.0
            let row = offs[y], threshRow = (y >> 3) * cols
            var prevBit: UInt32 = g[row] < t[threshRow] ? 1 : 0
            var column = 0
            while column < fullCols {
                let tb = t[threshRow &+ column]
                let start = column << 3
                if tb == 0 {
                    if prevBit != 0 {
                        let prev = Int(g[row &+ start &- 1]) &- Int(t[threshRow &+ column &- 1])
                        let next = Int(g[row &+ start])
                        let edge = Double(start) - 0.5 + Self.share(prev, next)
                        e0 = e1; e1 = e2; e2 = e3; e3 = e4; e4 = e5; e5 = edge
                        let span = e4 - e0 + e5 - e1
                        if e1 > e0 && span > 9.6 {
                            let m = span / 12
                            if e3 - e2 > m * 1.8 {
                                checkAndAdd(e0, e1, e2, e3, e4, e5, row: y, isLight: false, ownerRows: ownerRows, found: &found, owners: &owners)
                            }
                        }
                        prevBit = 0
                    }
                    column &+= 1
                    continue
                }
                let base = row &+ start
                let b7: UInt32 = g[base &+ 7] < tb ? 128 : 0
                let b0: UInt32 = g[base] < tb ? 1 : 0
                let b1: UInt32 = g[base &+ 1] < tb ? 2 : 0
                let b2: UInt32 = g[base &+ 2] < tb ? 4 : 0
                let b3: UInt32 = g[base &+ 3] < tb ? 8 : 0
                let b4: UInt32 = g[base &+ 4] < tb ? 16 : 0
                let b5: UInt32 = g[base &+ 5] < tb ? 32 : 0
                let b6: UInt32 = g[base &+ 6] < tb ? 64 : 0
                let mask = b0 | b1 | b2 | b3 | b4 | b5 | b6 | b7
                var changes = (mask ^ ((mask << 1) | prevBit)) & 0xFF
                prevBit = mask >> 7
                let ti = Int(tb)
                while changes != 0 {
                    let bit = changes.trailingZeroBitCount
                    changes &= changes &- 1
                    let prevT = bit == 0 ? Int(t[threshRow &+ column &- 1]) : ti
                    let prev = Int(g[base &+ bit &- 1]) &- prevT
                    let next = Int(g[base &+ bit]) &- ti
                    let edge = Double(start &+ bit) - 0.5 + Self.share(prev, next)
                    e0 = e1; e1 = e2; e2 = e3; e3 = e4; e4 = e5; e5 = edge
                    let span = e4 - e0 + e5 - e1
                    if e1 > e0 && span > 9.6 {
                        let m = span / 12
                        if e3 - e2 > m * 1.8 {
                            let ca = abs(e2 - e0 - m * 2), fd = abs(e5 - e3 - m * 2)
                            if ca < m * 0.6 && fd < m * 0.6 {
                                checkAndAdd(e0, e1, e2, e3, e4, e5, row: y, isLight: ((mask >> bit) & 1) != 0, ownerRows: ownerRows, found: &found, owners: &owners)
                            }
                        }
                    }
                }
                column &+= 1
            }
            if fullCols < cols {
                let tb = t[threshRow &+ fullCols]
                var x = fullCols << 3
                if tb == 0 {
                    if prevBit != 0 {
                        let prev = Int(g[row &+ x &- 1]) &- Int(t[threshRow &+ fullCols &- 1])
                        let next = Int(g[row &+ x])
                        let edge = Double(x) - 0.5 + Self.share(prev, next)
                        e0 = e1; e1 = e2; e2 = e3; e3 = e4; e4 = e5; e5 = edge
                        if e1 > e0 && e4 - e0 + e5 - e1 > 9.6 {
                            checkAndAdd(e0, e1, e2, e3, e4, e5, row: y, isLight: false, ownerRows: ownerRows, found: &found, owners: &owners)
                        }
                        prevBit = 0
                    }
                } else {
                    let ti = Int(tb)
                    while x < w {
                        let cur: UInt32 = g[row &+ x] < tb ? 1 : 0
                        if cur != prevBit {
                            let prevT = x == (fullCols << 3) ? Int(t[threshRow &+ fullCols &- 1]) : ti
                            let prev = Int(g[row &+ x &- 1]) &- prevT
                            let next = Int(g[row &+ x]) &- ti
                            let edge = Double(x) - 0.5 + Self.share(prev, next)
                            e0 = e1; e1 = e2; e2 = e3; e3 = e4; e4 = e5; e5 = edge
                            if e1 > e0 && e4 - e0 + e5 - e1 > 9.6 {
                                checkAndAdd(e0, e1, e2, e3, e4, e5, row: y, isLight: cur != 0, ownerRows: ownerRows, found: &found, owners: &owners)
                            }
                            prevBit = cur
                        }
                        x &+= 1
                    }
                }
            }
            if e2 > e1 && e5 - e1 + Double(w) - e2 > 9.6 {
                checkAndAdd(e1, e2, e3, e4, e5, Double(w), row: y, isLight: prevBit == 0, ownerRows: ownerRows, found: &found, owners: &owners)
            }
            y &+= Self.rowStep
        }
        return Array(found.sorted { $0.deviation < $1.deviation }.prefix(Self.maximumPatterns))
    }

    @inline(__always)
    private static func share(_ previous: Int, _ next: Int) -> Double {
        let ap = previous < 0 ? -previous : previous, an = next < 0 ? -next : next
        let total = ap &+ an
        return Double(ap) / Double(total > 1 ? total : 1)
    }

    private func add(_ runs: QRCodeRuns, row: Int, isLight: Bool, ownerRows: Int, to found: inout [QRCodeFinderPattern], _ owners: inout [Int]) {
        guard !isKnown(QRCodePoint(runs.middle, Double(row) + 0.5), isLight, ownerRows: ownerRows, found, owners),
              let pattern = finderPattern(x: Int(runs.middle), y: row, module: runs.module, isLight: isLight) else { return }
        let place = exactInvScale ? pattern.center * invScale : pattern.center / scale
        guard !isKnown(place, isLight, ownerRows: ownerRows, found, owners) else { return }
        owners[(Int(place.y) >> 3) * columns &+ (Int(place.x) >> 3)] = found.count
        found.append(pattern)
    }

    private func isKnown(_ place: QRCodePoint, _ isLight: Bool, ownerRows: Int, _ found: [QRCodeFinderPattern], _ owners: [Int]) -> Bool {
        let column = Int(place.x) >> 3, row = Int(place.y) >> 3
        let yStart = row > 0 ? row &- 1 : 0, yEnd = row &+ 1 < ownerRows ? row &+ 1 : ownerRows &- 1
        let xStart = column > 0 ? column &- 1 : 0, xEnd = column &+ 1 < columns ? column &+ 1 : columns &- 1
        var y = yStart
        while y <= yEnd {
            var idx = y * columns &+ xStart
            let endIdx = y * columns &+ xEnd
            while idx <= endIdx {
                let owner = owners[idx]
                if owner >= 0 {
                    let existing = found[owner]
                    if existing.isLight == isLight {
                        let existingPlace = exactInvScale ? existing.center * invScale : existing.center / scale
                        let offset = existingPlace - place
                        let near = max(1.5, exactInvScale ? existing.module * invScale : existing.module / scale)
                        if abs(offset.x) < near, abs(offset.y) < near * 1.5 { return true }
                    }
                }
                idx &+= 1
            }
            y &+= 1
        }
        return false
    }

    private func finderPattern(x: Int, y: Int, module: Double, isLight: Bool) -> QRCodeFinderPattern? {
        let limit = Int(module * 9) &+ 2, w = width, h = height
        @inline(__always)
        func runs(_ px: Double, _ py: Double, _ dx: Int, _ dy: Int) -> QRCodeRuns? {
            let ix = min(max(0, Int(px)), w &- 1), iy = min(max(0, Int(py)), h &- 1)
            let startDiff = difference(ix, iy)
            guard (startDiff < 0) != isLight,
                  let after = edges(ix, iy, dx, dy, limit, startDiff: startDiff),
                  let before = edges(ix, iy, -dx, -dy, limit, startDiff: startDiff) else { return nil }
            return QRCodeRuns((-before.2, -before.1, -before.0, after.0, after.1, after.2))
        }
        var cx = Double(x) + 0.5, cy = Double(y) + 0.5
        guard let first = runs(cx, cy, 0, 1) else { return nil }
        cy = min(max(0.5, cy + first.middle), Double(h) - 0.5).rounded(.down) + 0.5
        guard let across = runs(cx, cy, 1, 0) else { return nil }
        let middle = cx + across.middle
        guard let down = runs(middle, cy, 0, 1), max(across.module, down.module) < 2.5 * min(across.module, down.module) else { return nil }
        cx = middle; cy = cy + down.middle
        let d1 = runs(cx, cy, 1, 1), d2 = runs(cx, cy, 1, -1)
        guard (d1 != nil || d2 != nil), cx >= 0, cy >= 0, cx < Double(w), cy < Double(h) else { return nil }
        let root2 = 2.0.squareRoot()
        var smallest = min(across.module, down.module), diagCount = 0, devSum = 0.0
        if let d1 { smallest = min(smallest, d1.module * root2); diagCount &+= 1; devSum += d1.deviation }
        if let d2 { smallest = min(smallest, d2.module * root2); diagCount &+= 1; devSum += d2.deviation }
        let deviation = across.deviation + down.deviation + Double(2 &- diagCount) + devSum
        return QRCodeFinderPattern(center: QRCodePoint(cx, cy) * scale, module: smallest * scale, isLight: isLight, deviation: deviation)
    }

    @inline(__always)
    private func edges(_ x0: Int, _ y0: Int, _ dx: Int, _ dy: Int, _ limit: Int, startDiff: Int) -> (Double, Double, Double)? {
        var x = x0, y = y0, previous = startDiff, count = 0
        var f0 = 0.0, f1 = 0.0, f2 = 0.0
        let w = width, h = height, cols = columns
        let g = gray, offs = offsets, t = thresholds
        if dy == 0 {
            let row = offs[y], threshRow = (y >> 3) * cols
            var step = 1
            while step <= limit {
                x &+= dx
                if x < 0 || x >= w { return count == 2 ? (f1, f2, Double(step) - 0.5) : nil }
                let next = Int(g[row &+ x]) &- Int(t[threshRow &+ (x >> 3)])
                if (next ^ previous) < 0 {
                    f0 = f1; f1 = f2; f2 = Double(step &- 1) + Self.share(previous, next)
                    count &+= 1
                    if count == 3 { return (f0, f1, f2) }
                }
                previous = next
                step &+= 1
            }
            return nil
        }
        if dx == 0 {
            let xCol = x >> 3
            var thresh = Int(t[(y >> 3) * cols &+ xCol])
            var blockY = y >> 3
            var step = 1
            while step <= limit {
                y &+= dy
                if y < 0 || y >= h { return count == 2 ? (f1, f2, Double(step) - 0.5) : nil }
                let ny = y >> 3
                if ny != blockY {
                    blockY = ny
                    thresh = Int(t[ny * cols &+ xCol])
                }
                let next = Int(g[offs[y] &+ x]) &- thresh
                if (next ^ previous) < 0 {
                    f0 = f1; f1 = f2; f2 = Double(step &- 1) + Self.share(previous, next)
                    count &+= 1
                    if count == 3 { return (f0, f1, f2) }
                }
                previous = next
                step &+= 1
            }
            return nil
        }
        var step = 1
        while step <= limit {
            x &+= dx; y &+= dy
            if x < 0 || y < 0 || x >= w || y >= h { return count == 2 ? (f1, f2, Double(step) - 0.5) : nil }
            let next = Int(g[offs[y] &+ x]) &- Int(t[(y >> 3) * cols &+ (x >> 3)])
            if (next ^ previous) < 0 {
                f0 = f1; f1 = f2; f2 = Double(step &- 1) + Self.share(previous, next)
                count &+= 1
                if count == 3 { return (f0, f1, f2) }
            }
            previous = next
            step &+= 1
        }
        return nil
    }
}

struct QRCodeCorners {
    private static let neighbours = 8
    private static let maximumCount = 1024

    private struct NearItem {
        let pattern: QRCodeFinderPattern
        let offset: QRCodePoint
        let distSq: Double
        let modules: Double
    }

    let first: QRCodeFinderPattern
    let right: QRCodeFinderPattern
    let below: QRCodeFinderPattern
    private let error: Double

    static func groups(of patterns: [QRCodeFinderPattern]) -> [QRCodeCorners] {
        var groups: [QRCodeCorners] = []
        var near: [NearItem] = []
        near.reserveCapacity(patterns.count)
        var tailItems: [NearItem] = []
        tailItems.reserveCapacity(neighbours)
        let n = patterns.count
        var fi = 0
        while fi < n {
            let first = patterns[fi]
            let fm = first.module, fmMin = fm * 0.4, fmMax = fm * 2.5
            near.removeAll(keepingCapacity: true)
            var oi = 0
            while oi < n {
                let other = patterns[oi]
                let om = other.module
                if other.isLight == first.isLight && om > fmMin && om < fmMax {
                    let offset = other.center - first.center
                    let distSq = offset.x * offset.x + offset.y * offset.y
                    let prod = fm * om
                    if distSq >= 121.0 * prod && distSq <= 90_000.0 * prod {
                        let modules = (distSq / prod).squareRoot()
                        if modules >= 11 && modules <= 300 {
                            near.append(NearItem(pattern: other, offset: offset, distSq: distSq, modules: modules))
                        }
                    }
                }
                oi &+= 1
            }
            let nearCount: Int
            if near.count > neighbours * 2 {
                tailItems.removeAll(keepingCapacity: true)
                var k = neighbours
                while k < near.count {
                    let item = near[k], m = item.modules
                    if tailItems.count < neighbours {
                        tailItems.append(item)
                        var pos = tailItems.count &- 1
                        while pos > 0 && m < tailItems[pos &- 1].modules {
                            tailItems[pos] = tailItems[pos &- 1]
                            pos &-= 1
                        }
                        tailItems[pos] = item
                    } else if m < tailItems[neighbours &- 1].modules {
                        var pos = neighbours &- 1
                        while pos > 0 && m < tailItems[pos &- 1].modules {
                            tailItems[pos] = tailItems[pos &- 1]
                            pos &-= 1
                        }
                        tailItems[pos] = item
                    }
                    k &+= 1
                }
                for s in 0..<tailItems.count { near[neighbours &+ s] = tailItems[s] }
                nearCount = neighbours &+ tailItems.count
            } else {
                nearCount = near.count
            }
            var i = 1
            while i < nearCount {
                let key = near[i], keyM = key.modules
                var j = i &- 1
                while j >= 0 && near[j].modules > keyM { near[j &+ 1] = near[j]; j &-= 1 }
                near[j &+ 1] = key
                i &+= 1
            }
            var ai = 0
            while ai < nearCount {
                let a = near[ai]
                let aMod = a.modules, aLimit = aMod * 2.4, aDistSq = a.distSq
                let ax = a.offset.x, ay = a.offset.y, am = a.pattern.module
                var bi = ai &+ 1
                while bi < nearCount {
                    let b = near[bi]
                    if b.modules < aLimit {
                        let bx = b.offset.x, by = b.offset.y
                        let dot = ax * bx + ay * by
                        let prodSq = aDistSq * b.distSq
                        if dot * dot < 0.5625 * prodSq {
                            let cosine = abs(dot) / prodSq.squareRoot()
                            if cosine < 0.75 {
                                let isClockwise = ax * by > ay * bx
                                let bm = b.pattern.module
                                let maxMod = max(fm, max(am, bm)), minMod = min(fm, min(am, bm))
                                let error = cosine + b.modules / aMod + maxMod / minMod + aMod / 400
                                groups.append(QRCodeCorners(first: first, right: isClockwise ? a.pattern : b.pattern, below: isClockwise ? b.pattern : a.pattern, error: error))
                            }
                        }
                    }
                    bi &+= 1
                }
                ai &+= 1
            }
            fi &+= 1
        }
        return Array(groups.sorted { $0.error < $1.error }.prefix(maximumCount))
    }
}
