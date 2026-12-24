struct QRCodeFinderPattern {
    let center: QRCodePoint
    let module: Double
    let isLight: Bool
    let deviation: Double

    func isSame(as other: QRCodeFinderPattern) -> Bool {
        let offset = center - other.center, near = min(module, other.module) * 1.5
        return isLight == other.isLight && abs(offset.x) < near && abs(offset.y) < near && max(module, other.module) < 2 * min(module, other.module)
    }
}

struct QRCodeRuns {
    let module: Double
    let middle: Double
    let deviation: Double

    init?(_ edges: (Double, Double, Double, Double, Double, Double)) {
        let (a, b, c, d, e, f) = edges, module = (e - a + f - b) / 12
        let narrow = max(abs(c - a - module * 2), abs(f - d - module * 2)), wide = max(abs(e - c - module * 4), abs(d - b - module * 4))
        guard module > 0.8, narrow < module * 0.6, wide < module * 0.8, d - c > module * 1.8, min(b - a, c - b, e - d, f - e) > module * 0.15 else { return nil }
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

    private func finderPatterns() -> [QRCodeFinderPattern] {
        var found: [QRCodeFinderPattern] = [], owners = [Int](repeating: -1, count: thresholds.count)
        for y in stride(from: Self.rowStep / 2, to: height, by: Self.rowStep) {
            var edges = (0.0, 0.0, 0.0, 0.0, 0.0, 0.0), previous = difference(0, y)
            func meet(_ place: Double) {
                edges = (edges.1, edges.2, edges.3, edges.4, edges.5, place)
                guard edges.1 > edges.0, let runs = QRCodeRuns(edges), found.count < Self.maximumFinds else { return }
                add(runs, row: y, isLight: previous >= 0, to: &found, &owners)
            }
            for column in 0 ..< columns {
                let threshold = Int(thresholds[y >> 3 * columns + column]), row = offsets[y]
                let start = column << 3, end = min(width, start + 8)
                if threshold == 0, previous >= 0 { previous = Int(gray[row + end - 1]); continue }
                for x in start ..< end {
                    let next = Int(gray[row + x]) &- threshold
                    if (next < 0) != (previous < 0) { meet(Double(x) - 0.5 + Self.share(previous, next)) }
                    previous = next
                }
            }
            meet(Double(width))
        }
        return Array(found.sorted { $0.deviation < $1.deviation }.prefix(Self.maximumPatterns))
    }

    private static func share(_ previous: Int, _ next: Int) -> Double { Double(abs(previous)) / Double(max(1, abs(previous) + abs(next))) }

    private func add(_ runs: QRCodeRuns, row: Int, isLight: Bool, to found: inout [QRCodeFinderPattern], _ owners: inout [Int]) {
        guard !isKnown(QRCodePoint(runs.middle, Double(row) + 0.5), isLight, found, owners),
              let pattern = finderPattern(x: Int(runs.middle), y: row, module: runs.module, isLight: isLight) else { return }
        let place = pattern.center / scale
        guard !isKnown(place, isLight, found, owners) else { return }
        owners[Int(place.y) >> 3 * columns + Int(place.x) >> 3] = found.count
        found.append(pattern)
    }

    private func isKnown(_ place: QRCodePoint, _ isLight: Bool, _ found: [QRCodeFinderPattern], _ owners: [Int]) -> Bool {
        let column = Int(place.x) >> 3, row = Int(place.y) >> 3
        for y in max(0, row - 1) ... min(owners.count / columns - 1, row + 1) {
            for owner in owners[y * columns + max(0, column - 1) ... y * columns + min(columns - 1, column + 1)] where owner >= 0 && found[owner].isLight == isLight {
                let offset = found[owner].center / scale - place, near = max(1.5, found[owner].module / scale)
                if abs(offset.x) < near, abs(offset.y) < near * 1.5 { return true }
            }
        }
        return false
    }

    private func finderPattern(x: Int, y: Int, module: Double, isLight: Bool) -> QRCodeFinderPattern? {
        let limit = Int(module * 9) + 2
        func runs(_ place: QRCodePoint, _ dx: Int, _ dy: Int) -> QRCodeRuns? {
            let x = min(max(0, Int(place.x)), width - 1), y = min(max(0, Int(place.y)), height - 1)
            guard (difference(x, y) < 0) != isLight, let after = edges(x, y, dx, dy, limit), let before = edges(x, y, -dx, -dy, limit) else { return nil }
            return QRCodeRuns((-before.2, -before.1, -before.0, after.0, after.1, after.2))
        }
        var center = QRCodePoint(Double(x) + 0.5, Double(y) + 0.5)
        guard let first = runs(center, 0, 1) else { return nil }
        center.y = min(max(0.5, center.y + first.middle), Double(height) - 0.5).rounded(.down) + 0.5
        guard let across = runs(center, 1, 0) else { return nil }
        let middle = center.x + across.middle
        guard let down = runs(QRCodePoint(middle, center.y), 0, 1), max(across.module, down.module) < 2.5 * min(across.module, down.module) else { return nil }
        center = QRCodePoint(middle, center.y + down.middle)
        let diagonals = [runs(center, 1, 1), runs(center, 1, -1)].compactMap { $0 }
        guard !diagonals.isEmpty, center.x >= 0, center.y >= 0, center.x < Double(width), center.y < Double(height) else { return nil }
        let smallest = diagonals.reduce(min(across.module, down.module)) { min($0, $1.module * 2.0.squareRoot()) }
        let deviation = diagonals.reduce(across.deviation + down.deviation + Double(2 - diagonals.count)) { $0 + $1.deviation }
        return QRCodeFinderPattern(center: center * scale, module: smallest * scale, isLight: isLight, deviation: deviation)
    }

    private func edges(_ x: Int, _ y: Int, _ dx: Int, _ dy: Int, _ limit: Int) -> (Double, Double, Double)? {
        var x = x, y = y, previous = difference(x, y), count = 0, found = (0.0, 0.0, 0.0)
        for step in 1 ... limit {
            (x, y) = (x + dx, y + dy)
            guard x >= 0, y >= 0, x < width, y < height else { return count == 2 ? (found.1, found.2, Double(step) - 0.5) : nil }
            let next = difference(x, y)
            if (next < 0) != (previous < 0) {
                found = (found.1, found.2, Double(step - 1) + Self.share(previous, next))
                count += 1
                if count == 3 { return found }
            }
            previous = next
        }
        return nil
    }
}

struct QRCodeCorners {
    private static let neighbours = 8
    private static let maximumCount = 1024

    let first: QRCodeFinderPattern
    let right: QRCodeFinderPattern
    let below: QRCodeFinderPattern
    private let error: Double

    static func groups(of patterns: [QRCodeFinderPattern]) -> [QRCodeCorners] {
        var groups: [QRCodeCorners] = []
        for first in patterns {
            var near: [(pattern: QRCodeFinderPattern, offset: QRCodePoint, modules: Double)] = []
            for other in patterns where other.isLight == first.isLight && max(other.module, first.module) < 2.5 * min(other.module, first.module) {
                let offset = other.center - first.center, modules = ((offset * offset).sum() / (first.module * other.module)).squareRoot()
                if (11 ... 300).contains(modules) { near.append((other, offset, modules)) }
            }
            near = (near.prefix(neighbours) + near.dropFirst(neighbours).sorted { $0.modules < $1.modules }.prefix(neighbours)).sorted { $0.modules < $1.modules }
            for (index, a) in near.enumerated() {
                for b in near[(index + 1)...] where b.modules < a.modules * 2.4 {
                    let cosine = abs((a.offset * b.offset).sum()) / ((a.offset * a.offset).sum() * (b.offset * b.offset).sum()).squareRoot()
                    guard cosine < 0.75 else { continue }
                    let isClockwise = a.offset.x * b.offset.y > a.offset.y * b.offset.x, sizes = [first.module, a.pattern.module, b.pattern.module]
                    let error = cosine + b.modules / a.modules + (sizes.max() ?? 1) / (sizes.min() ?? 1) + a.modules / 400
                    groups.append(QRCodeCorners(first: first, right: isClockwise ? a.pattern : b.pattern, below: isClockwise ? b.pattern : a.pattern, error: error))
                }
            }
        }
        return Array(groups.sorted { $0.error < $1.error }.prefix(maximumCount))
    }
}
