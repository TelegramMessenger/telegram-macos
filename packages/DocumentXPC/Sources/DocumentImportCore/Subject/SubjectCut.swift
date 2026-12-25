import Foundation

typealias SubjectRows = (SIMD3<Float>, SIMD3<Float>, SIMD3<Float>)

struct SubjectColors {
    private static let parts = 5
    private static let rounds = 6
    private struct Lanes {
        var x = SIMD8<Float>.zero, y = SIMD8<Float>.zero, z = SIMD8<Float>.zero

        subscript(lane: Int) -> SIMD3<Float> {
            get { SIMD3(x[lane], y[lane], z[lane]) }
            set { (x[lane], y[lane], z[lane]) = (newValue.x, newValue.y, newValue.z) }
        }

        @inline(__always) func dot(_ other: Lanes) -> SIMD8<Float> { x * other.x + y * other.y + z * other.z }
        @inline(__always) func steps(to color: SIMD3<Float>) -> Lanes { Lanes(x: color.x - x, y: color.y - y, z: color.z - z) }
    }

    private var centers = Lanes(), rows = (Lanes(), Lanes(), Lanes()), offsets = SIMD8<Float>(repeating: -.infinity)

    init?(_ samples: [SIMD3<Float>]) {
        guard samples.count >= Self.parts * 4 else { return nil }
        var centers = [samples.reduce(.zero, +) / Float(samples.count)], nearest = [Float](repeating: .infinity, count: samples.count)
        while centers.count < Self.parts {
            let center = centers[centers.count - 1]
            var farthest = 0, reach = -Float.infinity
            for index in samples.indices {
                let distance = min(nearest[index], samples[index].distance(to: center))
                nearest[index] = distance
                if distance > reach { (reach, farthest) = (distance, index) }
            }
            centers.append(samples[farthest])
        }
        var owners = [Int](repeating: 0, count: samples.count)
        var lanes = Lanes()
        for _ in 0 ..< Self.rounds {
            for part in 0 ..< Self.parts { lanes[part] = centers[part] }
            var sums = [SIMD3<Float>](repeating: .zero, count: Self.parts), counts = [Float](repeating: 0, count: Self.parts)
            for index in samples.indices {
                let sample = samples[index], steps = lanes.steps(to: sample), distances = steps.dot(steps)
                var best = distances[0], owner = 0
                if distances[1] < best { (best, owner) = (distances[1], 1) }
                if distances[2] < best { (best, owner) = (distances[2], 2) }
                if distances[3] < best { (best, owner) = (distances[3], 3) }
                if distances[4] < best { owner = 4 }
                owners[index] = owner
                sums[owner] += sample
                counts[owner] += 1
            }
            for part in 0 ..< Self.parts where counts[part] > 0 { centers[part] = sums[part] / counts[part] }
        }
        var spreads = [SIMD3<Float>](repeating: .zero, count: Self.parts * 3), counts = [Float](repeating: 0, count: Self.parts)
        for index in samples.indices {
            let part = owners[index], step = samples[index] - centers[part]
            spreads[part * 3] += step * step.x
            spreads[part * 3 + 1] += step * step.y
            spreads[part * 3 + 2] += step * step.z
            counts[part] += 1
        }
        for part in 0 ..< Self.parts where counts[part] > 0 {
            var spread = (spreads[part * 3] / counts[part], spreads[part * 3 + 1] / counts[part], spreads[part * 3 + 2] / counts[part])
            spread.0.x += 4
            spread.1.y += 4
            spread.2.z += 4
            let (inverse, size) = Self.inverted(spread)
            self.centers[part] = centers[part]
            (self.rows.0[part], self.rows.1[part], self.rows.2[part]) = inverse
            offsets[part] = log(counts[part] / Float(samples.count)) - log(size) / 2
        }
    }

    @inline(__always)
    static func inverted(_ rows: SubjectRows) -> (rows: SubjectRows, size: Float) {
        func cross(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> SIMD3<Float> { SIMD3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x) }
        let first = cross(rows.1, rows.2), size = max(rows.0.dot(first), 1e-12)
        return ((first / size, cross(rows.2, rows.0) / size, cross(rows.0, rows.1) / size), size)
    }

    func cost(_ color: SIMD3<Float>) -> Float {
        let steps = centers.steps(to: color), turned = Lanes(x: rows.0.dot(steps), y: rows.1.dot(steps), z: rows.2.dot(steps))
        let scores = offsets - steps.dot(turned) / 2, best = max(max(max(scores[0], scores[1]), max(scores[2], scores[3])), scores[4])
        var sum: Float = 0
        for part in 0 ..< Self.parts {
            let step = scores[part] - best
            if step > -104 { sum += step == 0 ? 1 : exp(step) }
        }
        return -(best + log(sum))
    }
}

struct SubjectCut {
    private static let rounds = 4
    private static let smoothness: Float = 12
    private static let trust: Float = 1.2
    private static let certain: Float = 1e6

    static func mask(_ picture: SubjectPicture, hint: [Float], isCancelled: () -> Bool) -> [Bool]? {
        let grid = picture.grid, colors = picture.labs, isClear = picture.isClear, open = grid.openDirections(), offsets = grid.offsets, threshold = min(0.7, max(0.25, SubjectSaliency.threshold(hint)))
        var links = [Float](repeating: 0, count: grid.count * 8), mask = hint.map { $0 > threshold }
        var total: Float = 0, count: Float = 0
        for index in 0 ..< grid.count {
            for direction in 0 ..< 4 where open[index] >> UInt8(direction) & 1 == 1 {
                let step = colors[index] - colors[index + offsets[direction]], distance = step.dot(step)
                links[index * 8 + direction] = distance
                total += distance
                count += 1
            }
        }
        let sharpness = count / max(2 * total, 1e-6)
        for index in 0 ..< grid.count {
            for direction in 0 ..< 4 where open[index] >> UInt8(direction) & 1 == 1 {
                let weight = (Self.smoothness * exp(-links[index * 8 + direction] * sharpness) + 0.5) / SubjectGrid.steps[direction].length
                links[index * 8 + direction] = weight
                links[(index + offsets[direction]) * 8 + (direction ^ 4)] = weight
            }
        }
        let trusts = hint.map { value -> Float in
            let part = min(0.98, max(0.02, value <= threshold ? value / threshold / 2 : 0.5 + (value - threshold) / (1 - threshold) / 2))
            return Self.trust * log(part / (1 - part))
        }
        for _ in 0 ..< rounds {
            guard !isCancelled() else { return nil }
            let inside = mask.indices.filter { mask[$0] }, outside = mask.indices.filter { !mask[$0] && !isClear[$0] }
            guard let front = SubjectColors(inside.map { colors[$0] }) else { return mask.map { _ in false } }
            guard let behind = SubjectColors(outside.map { colors[$0] }) else { return mask }
            let terminals = mask.indices.map { index -> Float in
                isClear[index] ? -Self.certain : min(12, max(-12, behind.cost(colors[index]) - front.cost(colors[index]))) + trusts[index]
            }
            var flow = SubjectFlow(open: open, offsets: offsets, terminals: terminals, links: links)
            guard let next = flow.cut(isCancelled: isCancelled) else { return nil }
            if next == mask { break }
            mask = next
        }
        return mask
    }
}
