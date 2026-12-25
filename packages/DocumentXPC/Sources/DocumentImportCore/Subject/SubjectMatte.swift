import Foundation

struct SubjectMatte {
    private static let radius = 4
    private static let slack: Float = 1e-4
    private static let fringe = 3

    private let grid: SubjectGrid
    private let planes: [[Float]]

    init(_ picture: SubjectPicture, mask: [Bool]) {
        grid = picture.grid
        let grid = grid, alpha = mask.map { $0 ? Float(1) : 0 }, channels = (0 ..< 3).map { channel in picture.colors.map { $0[channel] } }
        func smooth(_ a: [Float], _ b: [Float]? = nil) -> [Float] { grid.smoothed(b.map { b in a.indices.map { a[$0] * b[$0] } } ?? a, radius: Self.radius) }
        let means = channels.map { smooth($0) }, share = smooth(alpha), mixed = channels.map { smooth($0, alpha) }
        let products = [(0, 0), (0, 1), (0, 2), (1, 1), (1, 2), (2, 2)].map { smooth(channels[$0.0], channels[$0.1]) }
        var slopes = [[Float]](repeating: [Float](repeating: 0, count: grid.count), count: 4)
        for index in 0 ..< grid.count {
            let mean = SIMD3(means[0][index], means[1][index], means[2][index]), part = SIMD3(mixed[0][index], mixed[1][index], mixed[2][index]) - mean * share[index]
            let values = products.map { $0[index] }
            var rows = [SIMD3(values[0], values[1], values[2]) - mean * mean.x, SIMD3(values[1], values[3], values[4]) - mean * mean.y, SIMD3(values[2], values[4], values[5]) - mean * mean.z]
            for row in 0 ..< 3 { rows[row][row] += Self.slack }
            let inverse = SubjectColors.inverted(rows).rows, slope = SIMD3(inverse[0].dot(part), inverse[1].dot(part), inverse[2].dot(part))
            for channel in 0 ..< 3 { slopes[channel][index] = slope[channel] }
            slopes[3][index] = share[index] - slope.dot(mean)
        }
        let near = grid.smoothed(alpha, radius: Self.fringe), wide = Self.radius * 2
        let share2 = grid.smoothed(alpha, radius: wide)
        let front = channels.map { channel in
            let sum = grid.smoothed(channel.indices.map { channel[$0] * alpha[$0] }, radius: wide)
            return sum.indices.map { share2[$0] > 1e-4 ? sum[$0] / share2[$0] : channel[$0] }
        }
        let behind = channels.map { channel in
            let sum = grid.smoothed(channel.indices.map { channel[$0] * (1 - alpha[$0]) }, radius: wide)
            return sum.indices.map { share2[$0] < 0.9999 ? sum[$0] / (1 - share2[$0]) : channel[$0] }
        }
        planes = slopes.map { smooth($0) } + [near] + front + behind
    }

    func bgra(_ pixels: [UInt8], width: Int, height: Int, bytesPerRow: Int, isBGRA: Bool, isCancelled: () -> Bool) -> Data? {
        let (red, blue) = isBGRA ? (2, 0) : (0, 2), across = Float(grid.width) / Float(width), down = Float(grid.height) / Float(height)
        var result = [UInt8](repeating: 0, count: width * height * 4), line = [[Float]](repeating: [Float](repeating: 0, count: grid.width), count: planes.count)
        for y in 0 ..< height {
            if y & 63 == 0, isCancelled() { return nil }
            let place = min(Float(grid.height - 1), max(0, (Float(y) + 0.5) * down - 0.5)), top = Int(place), part = place - Float(top), bottom = min(top + 1, grid.height - 1)
            for plane in planes.indices {
                for x in 0 ..< grid.width { line[plane][x] = planes[plane][top * grid.width + x] * (1 - part) + planes[plane][bottom * grid.width + x] * part }
            }
            for x in 0 ..< width {
                let place = min(Float(grid.width - 1), max(0, (Float(x) + 0.5) * across - 0.5)), left = Int(place), part = place - Float(left), right = min(left + 1, grid.width - 1)
                func value(_ plane: Int) -> Float { line[plane][left] * (1 - part) + line[plane][right] * part }
                let near = value(4)
                guard near > 0 else { continue }
                let source = y * bytesPerRow + x * 4, target = (y * width + x) * 4, opacity = Float(pixels[source + 3])
                guard opacity > 0 else { continue }
                var color = SIMD3(Float(pixels[source + red]), Float(pixels[source + 1]), Float(pixels[source + blue])) / opacity, alpha: Float = 1
                if near < 1 {
                    let guess = color.dot(SIMD3(value(0), value(1), value(2))) + value(3), edge = min(1, max(0, (guess - 0.15) / 0.7))
                    alpha = edge * edge * (3 - 2 * edge)
                    guard alpha > 0 else { continue }
                    if alpha < 1 {
                        let front = SIMD3(value(5), value(6), value(7)), behind = SIMD3(value(8), value(9), value(10))
                        color = front + alpha * (color - alpha * front - (1 - alpha) * behind)
                    }
                }
                let full = alpha * opacity
                for (offset, channel) in [(0, color.z), (1, color.y), (2, color.x)] { result[target + offset] = UInt8(min(full, max(0, channel * full)) + 0.5) }
                result[target + 3] = UInt8(full + 0.5)
            }
        }
        return Data(result)
    }
}
