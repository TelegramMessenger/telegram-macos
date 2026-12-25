import Foundation

struct SubjectColors {
    private static let parts = 5
    private static let rounds = 6
    private var mixture: [(center: SIMD3<Float>, rows: [SIMD3<Float>], offset: Float)] = []

    init?(_ samples: [SIMD3<Float>]) {
        guard samples.count >= Self.parts * 4 else { return nil }
        var centers = [samples.reduce(.zero, +) / Float(samples.count)]
        while centers.count < Self.parts {
            centers.append(samples.max { a, b in centers.map(a.distance).min()! < centers.map(b.distance).min()! }!)
        }
        var owners = [Int](repeating: 0, count: samples.count)
        for _ in 0 ..< Self.rounds {
            var sums = [(SIMD3<Float>, Float)](repeating: (.zero, 0), count: Self.parts)
            for (index, sample) in samples.enumerated() {
                var best = Float.infinity
                for (part, center) in centers.enumerated() {
                    let step = sample - center, distance = step.dot(step)
                    if distance < best { (best, owners[index]) = (distance, part) }
                }
                sums[owners[index]].0 += sample
                sums[owners[index]].1 += 1
            }
            for (part, sum) in sums.enumerated() where sum.1 > 0 { centers[part] = sum.0 / sum.1 }
        }
        var rows = [[SIMD3<Float>]](repeating: [.zero, .zero, .zero], count: Self.parts), counts = [Float](repeating: 0, count: Self.parts)
        for (index, sample) in samples.enumerated() {
            let part = owners[index], step = sample - centers[part]
            for row in 0 ..< 3 { rows[part][row] += step * step[row] }
            counts[part] += 1
        }
        for part in 0 ..< Self.parts where counts[part] > 0 {
            var spread = rows[part].map { $0 / counts[part] }
            for row in 0 ..< 3 { spread[row][row] += 4 }
            let (inverse, size) = Self.inverted(spread)
            mixture.append((centers[part], inverse, log(counts[part] / Float(samples.count)) - log(size) / 2))
        }
    }

    static func inverted(_ rows: [SIMD3<Float>]) -> (rows: [SIMD3<Float>], size: Float) {
        func cross(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> SIMD3<Float> { SIMD3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x) }
        let first = cross(rows[1], rows[2]), size = max(rows[0].dot(first), 1e-12)
        return ([first / size, cross(rows[2], rows[0]) / size, cross(rows[0], rows[1]) / size], size)
    }

    func cost(_ color: SIMD3<Float>) -> Float {
        var best = -Float.infinity, sum: Float = 0
        let scores = mixture.map { part -> Float in
            let step = color - part.center
            return part.offset - step.dot(SIMD3(part.rows[0].dot(step), part.rows[1].dot(step), part.rows[2].dot(step))) / 2
        }
        for score in scores { best = max(best, score) }
        for score in scores { sum += exp(score - best) }
        return -(best + log(sum))
    }
}

struct SubjectCut {
    private static let rounds = 4
    private static let smoothness: Float = 12
    private static let trust: Float = 1.2
    private static let certain: Float = 1e6

    static func mask(_ picture: SubjectPicture, hint: [Float], isCancelled: () -> Bool) -> [Bool]? {
        let grid = picture.grid, colors = picture.labs, threshold = min(0.7, max(0.25, SubjectSaliency.threshold(hint)))
        var links = [Float](repeating: 0, count: grid.count * 8), mask = hint.map { $0 > threshold }
        var total: Float = 0, count: Float = 0
        for index in 0 ..< grid.count {
            for direction in 0 ..< 4 {
                guard let other = grid.neighbor(index, direction) else { continue }
                let step = colors[index] - colors[other]
                links[index * 8 + direction] = step.dot(step)
                total += links[index * 8 + direction]
                count += 1
            }
        }
        let sharpness = count / max(2 * total, 1e-6)
        for index in 0 ..< grid.count {
            for direction in 0 ..< 4 {
                guard let other = grid.neighbor(index, direction) else { continue }
                let weight = (Self.smoothness * exp(-links[index * 8 + direction] * sharpness) + 0.5) / SubjectGrid.steps[direction].length
                links[index * 8 + direction] = weight
                links[other * 8 + (direction ^ 4)] = weight
            }
        }
        for _ in 0 ..< rounds {
            guard !isCancelled() else { return nil }
            let inside = mask.indices.filter { mask[$0] }, outside = mask.indices.filter { !mask[$0] && !picture.isClear[$0] }
            guard let front = SubjectColors(inside.map { colors[$0] }) else { return mask.map { _ in false } }
            guard let behind = SubjectColors(outside.map { colors[$0] }) else { return mask }
            let terminals = mask.indices.map { index -> Float in
                if picture.isClear[index] { return -Self.certain }
                let part = min(0.98, max(0.02, hint[index] <= threshold ? hint[index] / threshold / 2 : 0.5 + (hint[index] - threshold) / (1 - threshold) / 2))
                return min(12, max(-12, behind.cost(colors[index]) - front.cost(colors[index]))) + Self.trust * log(part / (1 - part))
            }
            var flow = SubjectFlow(grid, terminals: terminals, links: links)
            guard let next = flow.cut(isCancelled: isCancelled) else { return nil }
            if next == mask { break }
            mask = next
        }
        return mask
    }
}
