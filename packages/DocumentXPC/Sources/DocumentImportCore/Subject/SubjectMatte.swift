import Foundation

struct SubjectMatte {
    private static let radius = 4
    private static let slack: Float = 1e-4
    private static let fringe = 3

    private let grid: SubjectGrid
    private let near: [Float]
    private let slopes: [SIMD4<Float>]
    private let sides: [SIMD8<Float>]

    init(_ picture: SubjectPicture, mask: [Bool]) {
        grid = picture.grid
        let grid = grid, colors = picture.colors
        func wide(_ first: SIMD3<Float>, _ second: SIMD3<Float>, _ last: Float) -> SIMD8<Float> { SIMD8(first.x, first.y, first.z, second.x, second.y, second.z, last, 0) }
        let shares = grid.smoothed(colors.indices.map { index -> SIMD8<Float> in
            let color = colors[index], alpha: Float = mask[index] ? 1 : 0
            return wide(color, color * alpha, alpha)
        }, radius: Self.radius)
        let products = grid.smoothed(colors.map { wide($0 * $0.x, SIMD3($0.y * $0.y, $0.y * $0.z, $0.z * $0.z), 0) }, radius: Self.radius)
        slopes = grid.smoothed(shares.indices.map { index -> SIMD4<Float> in
            let share = shares[index], values = products[index], mean = SIMD3(share[0], share[1], share[2]), part = SIMD3(share[3], share[4], share[5]) - mean * share[6]
            var rows = (SIMD3(values[0], values[1], values[2]) - mean * mean.x, SIMD3(values[1], values[3], values[4]) - mean * mean.y, SIMD3(values[2], values[4], values[5]) - mean * mean.z)
            rows.0.x += Self.slack
            rows.1.y += Self.slack
            rows.2.z += Self.slack
            let inverse = SubjectColors.inverted(rows).rows, slope = SIMD3(inverse.0.dot(part), inverse.1.dot(part), inverse.2.dot(part))
            return SIMD4(slope, share[6] - slope.dot(mean))
        }, radius: Self.radius)
        near = grid.smoothed(mask.map { $0 ? Float(1) : 0 }, radius: Self.fringe)
        let sums = grid.smoothed(colors.indices.map { index -> SIMD8<Float> in
            let color = colors[index], alpha: Float = mask[index] ? 1 : 0
            return wide(color * alpha, color * (1 - alpha), alpha)
        }, radius: Self.radius * 2)
        sides = sums.indices.map { index in
            let sum = sums[index], share = sum[6], color = colors[index]
            return wide(share > 1e-4 ? SIMD3(sum[0], sum[1], sum[2]) / share : color, share < 0.9999 ? SIMD3(sum[3], sum[4], sum[5]) / (1 - share) : color, 0)
        }
    }

    func bgra(_ pixels: [UInt8], width: Int, height: Int, bytesPerRow: Int, isBGRA: Bool, isCancelled: () -> Bool) -> Data? {
        let (red, blue) = isBGRA ? (2, 0) : (0, 2), across = Float(grid.width) / Float(width), down = Float(grid.height) / Float(height)
        let places = (0 ..< width).map { x -> (left: Int, right: Int, part: Float) in
            let place = min(Float(grid.width - 1), max(0, (Float(x) + 0.5) * across - 0.5)), left = Int(place)
            return (left, min(left + 1, grid.width - 1), place - Float(left))
        }
        var result = [UInt8](repeating: 0, count: width * height * 4), line = [Float](repeating: 0, count: grid.width)
        for y in 0 ..< height {
            if y & 63 == 0, isCancelled() { return nil }
            let place = min(Float(grid.height - 1), max(0, (Float(y) + 0.5) * down - 0.5)), top = Int(place), part = place - Float(top), bottom = min(top + 1, grid.height - 1)
            let above = top * grid.width, below = bottom * grid.width
            for x in 0 ..< grid.width { line[x] = near[above + x] * (1 - part) + near[below + x] * part }
            func value<Value: SIMD>(_ planes: [Value], _ x: (left: Int, right: Int, part: Float)) -> Value where Value.Scalar == Float {
                let left = planes[above + x.left] * (1 - part) + planes[below + x.left] * part
                return left * (1 - x.part) + (planes[above + x.right] * (1 - part) + planes[below + x.right] * part) * x.part
            }
            for x in 0 ..< width {
                let place = places[x], near = line[place.left] * (1 - place.part) + line[place.right] * place.part
                guard near > 0 else { continue }
                let source = y * bytesPerRow + x * 4, target = (y * width + x) * 4, own = pixels[source + 3]
                guard own > 0 else { continue }
                if near >= 1 {
                    result[target] = min(own, pixels[source + blue])
                    result[target + 1] = min(own, pixels[source + 1])
                    result[target + 2] = min(own, pixels[source + red])
                    result[target + 3] = own
                    continue
                }
                let opacity = Float(own), slope = value(slopes, place)
                var color = SIMD3(Float(pixels[source + red]), Float(pixels[source + 1]), Float(pixels[source + blue])) / opacity
                let guess = color.dot(SIMD3(slope.x, slope.y, slope.z)) + slope.w, edge = min(1, max(0, (guess - 0.15) / 0.7)), alpha = edge * edge * (3 - 2 * edge)
                guard alpha > 0 else { continue }
                if alpha < 1 {
                    let side = value(sides, place), front = SIMD3(side[0], side[1], side[2]), behind = SIMD3(side[3], side[4], side[5])
                    color = front + alpha * (color - alpha * front - (1 - alpha) * behind)
                }
                let full = alpha * opacity
                func byte(_ channel: Float) -> UInt8 { UInt8(min(full, max(0, channel * full)) + 0.5) }
                result[target] = byte(color.z)
                result[target + 1] = byte(color.y)
                result[target + 2] = byte(color.x)
                result[target + 3] = UInt8(full + 0.5)
            }
        }
        return Data(result)
    }
}
