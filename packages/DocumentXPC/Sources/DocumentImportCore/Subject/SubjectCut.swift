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
