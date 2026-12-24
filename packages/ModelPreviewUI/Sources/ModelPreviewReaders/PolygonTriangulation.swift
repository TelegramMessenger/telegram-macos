enum PolygonTriangulation {
    private static let maxEarCorners = 128

    static func corners(_ points: [SIMD3<Float>]) -> [(Int, Int, Int)] {
        let count = points.count
        guard count > 3, count <= maxEarCorners else { return fan(count) }
        var normal = SIMD3<Float>.zero
        for index in 0 ..< count {
            let a = points[index], b = points[(index + 1) % count]
            normal += SIMD3((a.y - b.y) * (a.z + b.z), (a.z - b.z) * (a.x + b.x), (a.x - b.x) * (a.y + b.y))
        }
        if count == 4, dot(cross(points[1] - points[0], points[2] - points[0]), normal) > 0,
           dot(cross(points[2] - points[0], points[3] - points[0]), normal) > 0 {
            return fan(count)
        }
        var remaining = Array(0 ..< count)
        var start = 0
        var result: [(Int, Int, Int)] = []
        while remaining.count > 3 {
            var clipped = false
            for step in remaining.indices {
                let index = (start + step) % remaining.count
                let previous = remaining[(index + remaining.count - 1) % remaining.count]
                let current = remaining[index]
                let next = remaining[(index + 1) % remaining.count]
                let a = points[previous], b = points[current], c = points[next]
                guard dot(cross(b - a, c - a), normal) > 0 else { continue }
                let blocked = remaining.contains { other in
                    guard other != previous, other != current, other != next else { return false }
                    let p = points[other]
                    return dot(cross(b - a, p - a), normal) > 0 && dot(cross(c - b, p - b), normal) > 0 && dot(cross(a - c, p - c), normal) > 0
                }
                if !blocked {
                    result.append((previous, current, next))
                    remaining.remove(at: index)
                    start = (index + remaining.count - 1) % remaining.count
                    clipped = true
                    break
                }
            }
            if !clipped {
                return fan(count)
            }
        }
        result.append((remaining[0], remaining[1], remaining[2]))
        return result
    }

    private static func fan(_ count: Int) -> [(Int, Int, Int)] {
        count < 3 ? [] : (1 ..< count - 1).map { (0, $0, $0 + 1) }
    }

    static func cross(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> SIMD3<Float> {
        SIMD3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
    }

    static func dot(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float {
        (a * b).sum()
    }
}
