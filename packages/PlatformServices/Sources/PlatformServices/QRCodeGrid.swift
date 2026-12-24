struct QRCodeGrid {
    private static let pixelsPerModule = 4.0
    private static let minimumTiming = 0.55
    private static let minimumAlignmentEdges = 13
    private static let alignmentEdges = [(0.5, 0.0), (1.5, -1), (1.5, 0), (1.5, 1), (-0.5, 0), (-1.5, -1), (-1.5, 0), (-1.5, 1)]
    private static let sampleOffsets = [QRCodePoint(0.5, 0.5), QRCodePoint(0.3, 0.5), QRCodePoint(0.7, 0.5), QRCodePoint(0.5, 0.3), QRCodePoint(0.5, 0.7)]

    let version: QRCodeVersion
    private let picture: QRCodePicture
    private let isLight: Bool
    private let modules: QRCodeProjection
    private let places: QRCodeProjection
    private var shifts: [QRCodePoint] = []

    private var size: Int { version.size }

    init?(_ corners: QRCodeCorners, in levels: [QRCodePicture]) {
        let patterns = [corners.first, corners.right, corners.below], module = patterns.map(\.module).min() ?? 1, isLight = corners.first.isLight
        guard let picture = levels.last(where: { $0.scale * Self.pixelsPerModule <= module }) ?? levels.first else { return nil }
        let across = corners.right.center - corners.first.center, down = corners.below.center - corners.first.center
        let width = (across * across).sum().squareRoot(), height = (down * down).sum().squareRoot()
        let rings = patterns.compactMap { pattern -> (x: Ring, y: Ring)? in
            guard let x = Ring(pattern, along: across / width, beside: down / height, in: picture),
                  let y = Ring(pattern, along: down / height, beside: across / width, in: picture) else { return nil }
            return (x, y)
        }
        guard rings.count == 3 else { return nil }
        let columns = width / (rings[0].x.module * rings[1].x.module).squareRoot(), rows = height / (rings[0].y.module * rings[2].y.module).squareRoot()
        guard (10 ... 200).contains(columns), (10 ... 200).contains(rows), max(columns, rows) < 1.4 * min(columns, rows) else { return nil }

        func grid(_ number: Int) -> QRCodeGrid? {
            guard let version = QRCodeVersion(number) else { return nil }
            let near = 3.5, far = Double(version.size) - near
            let x = zip(rings, [near, far, near]).flatMap { ring, center in ring.x.edges.map { QRCodeLine(place: $0.place, isAcross: true, position: center + $0.offset) } }
            let y = zip(rings, [near, near, far]).flatMap { ring, center in ring.y.edges.map { QRCodeLine(place: $0.place, isAcross: false, position: center + $0.offset) } }
            return QRCodeGrid(version, x + y, picture, isLight)
        }

        let estimate = ((columns + rows) / 2 - 10) / 4, nearest = Int(estimate.rounded()), reach = 1 + nearest / 16
        let numbers = (nearest - reach ... nearest + reach).sorted { abs(Double($0) - estimate) < abs(Double($1) - estimate) }
        guard let best = numbers.compactMap(grid).map({ ($0, $0.timing()) }).max(by: { $0.1 < $1.1 }), best.1 >= Self.minimumTiming else { return nil }
        self = best.0
        align()
    }

    private init?(_ version: QRCodeVersion, _ lines: [QRCodeLine], _ picture: QRCodePicture, _ isLight: Bool) {
        guard let modules = QRCodeProjection(modulesFrom: lines, size: version.size) else { return nil }
        (self.version, self.picture, self.isLight, self.modules, places) = (version, picture, isLight, modules, modules.inverse)
        let depths = [QRCodePoint(0, 0), QRCodePoint(1, 0), QRCodePoint(0, 1), QRCodePoint(1, 1)].map { places.depth($0 * Double(version.size)) }
        guard depths.allSatisfy({ $0 > 0 }) || depths.allSatisfy({ $0 < 0 }) else { return nil }
    }

    func corner(_ x: Double, _ y: Double) -> QRCodePoint {
        let module = QRCodePoint(x, y) * Double(size)
        return places(module + shift(at: module))
    }

    func contains(_ place: QRCodePoint) -> Bool {
        let module = modules(place)
        return module.x > 0 && module.y > 0 && module.x < Double(size) && module.y < Double(size)
    }

    private func value(_ x: Double, _ y: Double) -> Double { picture.value(places(QRCodePoint(x, y))) }

    private func timing() -> Double {
        let shares = [true, false].map { isAcross -> Double in
            let values = (7 ... size - 8).map { isAcross ? value(Double($0) + 0.5, 6.5) : value(6.5, Double($0) + 0.5) }
            let right = values.indices.dropFirst().dropLast().filter { index in
                let around = (values[index - 1] + values[index + 1]) / 2
                return index & 1 == (isLight ? 0 : 1) ? values[index] < around : values[index] > around
            }
            return Double(right.count) / Double(values.count - 2)
        }
        return (shares[0] + shares[1]) / 4 + max(shares[0], shares[1]) / 2
    }

    private mutating func align() {
        let centers = version.centers, count = centers.count
        for index in 0 ..< count * count {
            let x = centers[index % count], y = centers[index / count], center = QRCodePoint(Double(x) + 0.5, Double(y) + 0.5)
            let left = index % count > 0 ? shifts[index - 1] : nil, above = index >= count ? shifts[index - count] : nil
            let near = left ?? above ?? .zero, start = (near + (above ?? near)) / 2
            shifts.append(version.isCorner(x, y) ? .zero : alignmentShift(at: center, from: start) ?? start)
        }
    }

    private func alignmentShift(at center: QRCodePoint, from start: QRCodePoint) -> QRCodePoint? {
        let reach = 4, side = 2 * reach + 9, corner = center + start - Double(reach + 4) / 2
        let values = (0 ..< side * side).map { picture.value(places(corner + QRCodePoint(Double($0 % side), Double($0 / side)) / 2)) }
        var best = (score: 6.0, shift: start)
        for y in 0 ... 2 * reach {
            for x in 0 ... 2 * reach {
                var light = 0.0, dark = 0.0
                for row in -2 ... 2 {
                    for column in -2 ... 2 {
                        let value = values[(y + row * 2 + 4) * side + x + column * 2 + 4]
                        if max(abs(row), abs(column)) == 1 { light += value } else { dark += value }
                    }
                }
                let score = (light / 8 - dark / 17) * (isLight ? -1 : 1) - Double(abs(x - reach) + abs(y - reach)) / 2
                if score > best.score { best = (score, start + QRCodePoint(Double(x - reach), Double(y - reach)) / 2) }
            }
        }
        let middle = center + best.shift
        var offsets = QRCodePoint.zero, count = 0
        for (axis, beside) in [(QRCodePoint(1, 0), QRCodePoint(0, 1)), (QRCodePoint(0, 1), QRCodePoint(1, 0))] {
            var found: [Double] = []
            for (distance, side) in Self.alignmentEdges {
                let place = middle + axis * distance + beside * side
                if let offset = edgeOffset(place, axis, isRising: distance == 0.5 || distance == -1.5) { found.append(offset) }
            }
            count += found.count
            offsets += axis * (found.reduce(0, +) / Double(max(1, found.count)))
        }
        return count >= Self.minimumAlignmentEdges ? best.shift + offsets : nil
    }

    private func edgeOffset(_ middle: QRCodePoint, _ axis: QRCodePoint, isRising: Bool) -> Double? {
        let values = [-0.5, -0.25, 0, 0.25, 0.5].map { picture.value(places(middle + axis * $0)) }
        let rise = values[4] - values[0], target = (values[0] + values[4]) / 2
        guard (isRising != isLight ? rise : -rise) > 4, let step = (1 ... 4).first(where: { (values[$0 - 1] < target) != (values[$0] < target) }) else { return nil }
        let share = (target - values[step - 1]) / (values[step] - values[step - 1])
        return (Double(step) - 3 + share) / 4
    }

    private func shift(at module: QRCodePoint) -> QRCodePoint {
        let centers = version.centers, count = centers.count
        guard count > 0 else { return .zero }
        func span(_ place: Double) -> (Int, Double) {
            let next = (1 ..< count - 1).first { Double(centers[$0]) > place } ?? count - 1
            return (next, (place - 0.5 - Double(centers[next - 1])) / Double(centers[next] - centers[next - 1]))
        }
        let (column, across) = span(module.x), (row, down) = span(module.y)
        let upper = shifts[(row - 1) * count + column - 1] * (1 - across) + shifts[(row - 1) * count + column] * across
        let lower = shifts[row * count + column - 1] * (1 - across) + shifts[row * count + column] * across
        return upper * (1 - down) + lower * down
    }

    func message() -> (QRCodeMessage, isMirrored: Bool)? {
        func decode(_ values: [UInt8]) -> (QRCodeMessage, Bool)? {
            let thresholds = QRCodePicture.thresholds(values, width: size), columns = (size + 3) >> 2
            let isDark = values.indices.map { (values[$0] < thresholds[($0 / size) >> 2 * columns + ($0 % size) >> 2]) != isLight }
            if let message = version.message(in: isDark) { return (message, false) }
            return version.message(in: isDark.indices.map { isDark[$0 % size * size + $0 / size] }).map { ($0, true) }
        }
        let values = samples()
        return decode(values) ?? decode(sharpened(values))
    }

    private func samples() -> [UInt8] {
        (0 ..< size * size).map { index in
            let corner = QRCodePoint(Double(index % size), Double(index / size)), module = corner + shift(at: corner + 0.5)
            return UInt8(Self.sampleOffsets.reduce(0) { $0 + picture.value(places(module + $1)) } / Double(Self.sampleOffsets.count))
        }
    }

    private func sharpened(_ samples: [UInt8]) -> [UInt8] {
        let seen = samples.map { Int64($0) << 4 }, low = seen.min() ?? 0, high = seen.max() ?? 0
        var result = seen
        for _ in 0 ..< 8 {
            let blurred = QRCodePicture.spread(result, width: size, center: 2)
            for index in result.indices { result[index] = max(low, min(high, result[index] + seen[index] - blurred[index] >> 4)) }
        }
        return result.map { UInt8($0 >> 4) }
    }
}

private struct Ring {
    let edges: [(place: QRCodePoint, offset: Double)]
    let module: Double

    init?(_ pattern: QRCodeFinderPattern, along axis: QRCodePoint, beside side: QRCodePoint, in picture: QRCodePicture) {
        let step = axis * (pattern.module / 4)
        var edges: [(QRCodePoint, Double)] = [], modules: [Double] = []
        for offset in [-0.7, 0, 0.7] {
            let start = pattern.center + side * (offset * pattern.module)
            guard let after = picture.edges(from: start, by: step, isLight: pattern.isLight), let before = picture.edges(from: start, by: -step, isLight: pattern.isLight),
                  let runs = QRCodeRuns((-before.2, -before.1, -before.0, after.0, after.1, after.2)) else { continue }
            modules.append(runs.module * pattern.module / 4)
            for (distance, offset) in [(-before.2, -3.5), (-before.1, -2.5), (-before.0, -1.5), (after.0, 1.5), (after.1, 2.5), (after.2, 3.5)] {
                edges.append((start + step * distance, offset))
            }
        }
        guard !modules.isEmpty else { return nil }
        (self.edges, module) = (edges, modules.reduce(0, +) / Double(modules.count))
    }
}

extension QRCodePicture {
    fileprivate func edges(from start: QRCodePoint, by step: QRCodePoint, isLight: Bool) -> (Double, Double, Double)? {
        var previous = difference(start), count = 0, found = (0.0, 0.0, 0.0)
        guard (previous < 0) != isLight else { return nil }
        for index in 1 ... 40 {
            let place = start + step * Double(index)
            guard place.x >= 0, place.y >= 0, place.x < Double(width) * scale, place.y < Double(height) * scale else {
                return count == 2 ? (found.1, found.2, Double(index) - 0.5) : nil
            }
            let next = difference(place)
            if (next < 0) != (previous < 0) {
                found = (found.1, found.2, Double(index - 1) + abs(previous) / max(1e-9, abs(previous) + abs(next)))
                count += 1
                if count == 3 { return found }
            }
            previous = next
        }
        return nil
    }
}
