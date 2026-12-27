import Foundation

struct SubjectGrid {
    static let steps: [(x: Int, y: Int, length: Float)] = [(1, 0, 1), (0, 1, 1), (1, 1, 1.4142135), (-1, 1, 1.4142135), (-1, 0, 1), (0, -1, 1), (-1, -1, 1.4142135), (1, -1, 1.4142135)]
    let width: Int
    let height: Int
    var count: Int { width * height }

    func index(_ x: Int, _ y: Int) -> Int? { x >= 0 && x < width && y >= 0 && y < height ? y * width + x : nil }

    var offsets: [Int] { Self.steps.map { $0.y * width + $0.x } }

    func openDirections() -> [UInt8] {
        var open = [UInt8](repeating: 255, count: count)
        func close(_ index: Int, where isOutside: (Int) -> Bool) {
            for direction in Self.steps.indices where isOutside(direction) { open[index] &= ~(1 << UInt8(direction)) }
        }
        for x in 0 ..< width {
            close(x) { Self.steps[$0].y < 0 }
            close((height - 1) * width + x) { Self.steps[$0].y > 0 }
        }
        for y in 0 ..< height {
            close(y * width) { Self.steps[$0].x < 0 }
            close(y * width + width - 1) { Self.steps[$0].x > 0 }
        }
        return open
    }

    func regions(of values: [Int]) -> (labels: [Int], members: [[Int]]) {
        let straight = [0, 1, 4, 5].map { (bit: UInt8(1) << UInt8($0), offset: offsets[$0]) }, open = openDirections()
        var labels = [Int](repeating: -1, count: count), members: [[Int]] = []
        for start in 0 ..< count where labels[start] < 0 {
            let value = values[start], label = members.count
            var region = [start], next = 0
            labels[start] = label
            while next < region.count {
                let index = region[next], directions = open[index]
                for (bit, offset) in straight where directions & bit != 0 {
                    let other = index + offset
                    guard labels[other] < 0, values[other] == value else { continue }
                    labels[other] = label
                    region.append(other)
                }
                next += 1
            }
            members.append(region)
        }
        return (labels, members)
    }

    func smoothed<Value: SubjectSum>(_ plane: [Value], radius: Int) -> [Value] {
        var rows = [Value](repeating: .zero, count: count)
        for y in 0 ..< height {
            let start = y * width
            var sum = Value.zero
            for x in 0 ..< min(radius, width) { sum += plane[start + x] }
            for x in 0 ..< width {
                if x + radius < width { sum += plane[start + x + radius] }
                if x > radius { sum -= plane[start + x - radius - 1] }
                rows[start + x] = sum / Float(min(x + radius, width - 1) - max(x - radius, 0) + 1)
            }
        }
        var sums = [Value](repeating: .zero, count: width), result = [Value](repeating: .zero, count: count)
        for y in 0 ..< min(radius, height) { for x in 0 ..< width { sums[x] += rows[y * width + x] } }
        for y in 0 ..< height {
            let size = Float(min(y + radius, height - 1) - max(y - radius, 0) + 1), start = y * width
            let added = y + radius < height ? (y + radius) * width : nil, removed = y > radius ? (y - radius - 1) * width : nil
            for x in 0 ..< width {
                var sum = sums[x]
                if let added { sum += rows[added + x] }
                if let removed { sum -= rows[removed + x] }
                sums[x] = sum
                result[start + x] = sum / size
            }
        }
        return result
    }
}

protocol SubjectSum {
    static var zero: Self { get }
    static func += (sum: inout Self, value: Self)
    static func -= (sum: inout Self, value: Self)
    static func / (sum: Self, count: Float) -> Self
}

extension Float: SubjectSum {}
extension SIMD4: SubjectSum where Scalar == Float {}
extension SIMD8: SubjectSum where Scalar == Float {}

extension SIMD3 where Scalar == Float {
    @inline(__always) func dot(_ other: Self) -> Float { (self * other).sum() }
    @inline(__always) func distance(to other: Self) -> Float { let step = self - other; return step.dot(step).squareRoot() }
}
