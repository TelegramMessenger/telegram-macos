import Foundation

enum StickerOutline {
    static func trace(_ rgba: Data, side: Int) -> [CGPoint]? {
        guard (1...256).contains(side), rgba.count == side * side * 4 else { return nil }
        let pitch = side + 1
        var edges = [UInt8](repeating: 0, count: pitch * pitch)
        var peak: UInt8 = 0
        for index in stride(from: rgba.startIndex + 3, to: rgba.endIndex, by: 4) {
            peak = max(peak, rgba[index])
        }
        guard peak > 0 else { return nil }
        func filled(_ x: Int, _ y: Int) -> Bool {
            (0..<side).contains(x) && (0..<side).contains(y) && rgba[rgba.startIndex + 4 * (y * side + x) + 3] > peak / 2
        }
        let east: UInt8 = 1, south: UInt8 = 2, west: UInt8 = 4, north: UInt8 = 8
        for y in 0..<side {
            for x in 0..<side where filled(x, y) {
                let i = y * pitch + x
                if !filled(x, y - 1) { edges[i] |= east }
                if !filled(x + 1, y) { edges[i + 1] |= south }
                if !filled(x, y + 1) { edges[i + pitch + 1] |= west }
                if !filled(x - 1, y) { edges[i + pitch] |= north }
            }
        }
        let steps = [1, pitch, -1, -pitch]
        var best = [CGPoint]()
        var bestArea = 0
        for start in edges.indices where edges[start] & east != 0 {
            var points = [CGPoint]()
            var i = start, direction = 0
            var maxX = 0, minX = side, maxY = 0, minY = side, signedArea = 0
            repeat {
                let x = i % pitch, y = i / pitch
                minX = min(minX, x)
                maxX = max(maxX, x)
                maxY = max(maxY, y)
                minY = min(minY, y)
                let next = i + steps[direction]
                signedArea += x * (next / pitch - y)
                edges[i] &= ~(1 << direction)
                let previous = direction
                i = next
                if i != start {
                    let right = (previous + 1) % 4
                    if edges[i] & (1 << right) != 0 { direction = right }
                    else if edges[i] & (1 << previous) == 0 { direction = (previous + 3) % 4 }
                }
                if previous != direction || i == start {
                    points.append(CGPoint(x: Double(i % pitch), y: Double(i / pitch)))
                }
            } while i != start
            guard signedArea > 0 else { continue }
            let area = (maxX - minX) * (maxY - minY)
            if area > bestArea {
                best = points
                bestArea = area
            }
        }
        guard best.count >= 3 else { return nil }
        return simplify(best).map { CGPoint(x: $0.x / CGFloat(side), y: $0.y / CGFloat(side)) }
    }

    private static func simplify(_ points: [CGPoint]) -> [CGPoint] {
        let strideSize = (points.count + 2047) / 2048
        let path = stride(from: 0, to: points.count, by: strideSize).map { points[$0] } + [points[0]]
        var keep = [Bool](repeating: false, count: path.count)
        keep[0] = true
        var pending = [(0, path.count - 1)]
        while let (first, last) = pending.popLast() {
            let a = path[first], b = path[last]
            let dx = b.x - a.x, dy = b.y - a.y
            let length = dx * dx + dy * dy
            var farthest = first
            var distance: CGFloat = 0.75 * 0.75
            for i in (first + 1)..<last {
                let x = path[i].x - a.x, y = path[i].y - a.y
                let t = length == 0 ? 0 : min(1, max(0, (x * dx + y * dy) / length))
                let u = x - t * dx, v = y - t * dy
                if u * u + v * v > distance {
                    distance = u * u + v * v
                    farthest = i
                }
            }
            if farthest != first {
                keep[farthest] = true
                pending.append((first, farthest))
                pending.append((farthest, last))
            }
        }
        let result = path.indices.compactMap { keep[$0] ? path[$0] : nil }
        return result.count >= 3 ? result : points
    }
}
