import Foundation

struct SubjectGrid {
    static let steps: [(x: Int, y: Int, length: Float)] = [(1, 0, 1), (0, 1, 1), (1, 1, 1.4142135), (-1, 1, 1.4142135), (-1, 0, 1), (0, -1, 1), (-1, -1, 1.4142135), (1, -1, 1.4142135)]
    let width: Int
    let height: Int
    var count: Int { width * height }

    func neighbor(_ index: Int, _ direction: Int) -> Int? {
        let step = Self.steps[direction]
        return self.index(index % width + step.x, index / width + step.y)
    }

    func index(_ x: Int, _ y: Int) -> Int? { x >= 0 && x < width && y >= 0 && y < height ? y * width + x : nil }

    func isEdge(_ index: Int) -> Bool {
        let x = index % width, y = index / width
        return x == 0 || y == 0 || x == width - 1 || y == height - 1
    }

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

extension SubjectGrid {
    func closed(_ mask: [Bool], radius: Int) -> [Bool] {
        let wide = smoothed(mask.map { $0 ? Float(1) : 0 }, radius: radius).map { $0 > 1e-4 }
        let back = smoothed(wide.map { $0 ? Float(0) : 1 }, radius: radius)
        return mask.indices.map { mask[$0] || back[$0] < 1e-4 }
    }
}

struct SubjectPoints {
    private var parts: [(x: SIMD8<Float>, y: SIMD8<Float>, z: SIMD8<Float>)]

    init(_ colors: [SIMD3<Float>], width: Int, height: Int) {
        let blocks = (width + 7) / 8
        parts = [(x: SIMD8<Float>, y: SIMD8<Float>, z: SIMD8<Float>)](repeating: (.zero, .zero, .zero), count: blocks * height)
        for y in 0 ..< height { for x in 0 ..< width { self[y * blocks + x / 8, x % 8] = colors[y * width + x] } }
    }

    subscript(index: Int, lane: Int) -> SIMD3<Float> {
        get { SIMD3(parts[index].x[lane], parts[index].y[lane], parts[index].z[lane]) }
        set { (parts[index].x[lane], parts[index].y[lane], parts[index].z[lane]) = (newValue.x, newValue.y, newValue.z) }
    }

    @inline(__always)
    func squaredDistances(_ index: Int, to color: SIMD3<Float>) -> SIMD8<Float> {
        let part = parts[index], x = part.x - color.x, y = part.y - color.y, z = part.z - color.z
        return x * x + y * y + z * z
    }
}

struct SubjectPicture {
    private static let longestSide = 320
    private static let linear: [Float] = (0 ..< 256).map { value in
        let part = Double(value) / 255
        return Float(part <= 0.04045 ? part / 12.92 : pow((part + 0.055) / 1.055, 2.4))
    }

    let grid: SubjectGrid
    private(set) var colors: [SIMD3<Float>] = []
    private(set) var labs: [SIMD3<Float>] = []
    private(set) var isClear: [Bool] = []

    init(_ pixels: [UInt8], width: Int, height: Int, bytesPerRow: Int, isBGRA: Bool) {
        let scale = min(1, Double(Self.longestSide) / Double(max(width, height)))
        grid = SubjectGrid(width: max(1, Int((Double(width) * scale).rounded())), height: max(1, Int((Double(height) * scale).rounded())))
        colors.reserveCapacity(grid.count)
        labs.reserveCapacity(grid.count)
        isClear.reserveCapacity(grid.count)
        let (red, blue) = isBGRA ? (2, 0) : (0, 2)
        let across = (0 ..< grid.width).map { [grid] x in (x * width / grid.width) ..< max(x * width / grid.width + 1, (x + 1) * width / grid.width) }
        for y in 0 ..< grid.height {
            let rows = (y * height / grid.height) ..< max(y * height / grid.height + 1, (y + 1) * height / grid.height)
            for x in 0 ..< grid.width {
                let columns = across[x]
                var sum = SIMD4<UInt32>.zero
                for row in rows {
                    for column in columns {
                        let place = row * bytesPerRow + column * 4
                        sum &+= SIMD4(UInt32(pixels[place + red]), UInt32(pixels[place + 1]), UInt32(pixels[place + blue]), UInt32(pixels[place + 3]))
                    }
                }
                let scale = 1 / Float(max(1, sum.w)), color = SIMD3(Float(sum.x), Float(sum.y), Float(sum.z)) * scale
                colors.append(color)
                labs.append(Self.lab(color))
                isClear.append(Int(sum.w) < 128 * rows.count * columns.count)
            }
        }
    }

    func contrast(around region: [Int], isInside: (Int) -> Bool) -> Float {
        let labs = labs, steps = SubjectGrid.steps.filter { $0.length == 1 }
        var sum: Float = 0, count: Float = 0
        for index in region {
            let x = index % grid.width, y = index / grid.width
            for step in steps {
                guard let next = grid.index(x + step.x, y + step.y), !isInside(next) else { continue }
                let inner = grid.index(x - 2 * step.x, y - 2 * step.y).flatMap { isInside($0) ? $0 : nil } ?? index
                let outer = grid.index(x + 3 * step.x, y + 3 * step.y).flatMap { isInside($0) ? nil : $0 } ?? next
                sum += labs[inner].distance(to: labs[outer])
                count += 1
            }
        }
        return sum / max(1, count)
    }

    private static func lab(_ color: SIMD3<Float>) -> SIMD3<Float> {
        func light(_ value: Float) -> Float { linear[min(255, max(0, Int(value * 255 + 0.5)))] }
        func root(_ value: Float) -> Float { value > 0.008856 ? cbrt(value) : 7.787 * value + 0.137931 }
        let red = light(color.x), green = light(color.y), blue = light(color.z)
        let x = root((0.4124564 * red + 0.3575761 * green + 0.1804375 * blue) / 0.95047)
        let y = root(0.2126729 * red + 0.7151522 * green + 0.0721750 * blue)
        let z = root((0.0193339 * red + 0.1191920 * green + 0.9503041 * blue) / 1.08883)
        return SIMD3(116 * y - 16, 500 * (x - y), 200 * (y - z))
    }
}

extension SIMD3 where Scalar == Float {
    @inline(__always) func dot(_ other: Self) -> Float { (self * other).sum() }
    @inline(__always) func distance(to other: Self) -> Float { let step = self - other; return step.dot(step).squareRoot() }
}
