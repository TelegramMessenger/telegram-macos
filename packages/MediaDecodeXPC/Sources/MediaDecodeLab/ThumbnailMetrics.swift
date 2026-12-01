import Foundation

func mediaLabThumbnailSSIM(_ left: [UInt8], _ right: [UInt8], width: Int, height: Int) -> Double {
    guard width > 0, height > 0, left.count == width * height * 4, right.count == left.count else { return .nan }
    var total = 0.0
    var windows = 0
    for y in stride(from: 0, to: height, by: 8) {
        for x in stride(from: 0, to: width, by: 8) {
            let count = Double(min(8, height - y) * min(8, width - x))
            for channel in 0 ..< 3 {
                var a = 0.0, b = 0.0, aa = 0.0, bb = 0.0, ab = 0.0
                for row in y ..< min(y + 8, height) {
                    for column in x ..< min(x + 8, width) {
                        let index = (row * width + column) * 4 + channel
                        let l = Double(left[index]), r = Double(right[index])
                        a += l; b += r; aa += l * l; bb += r * r; ab += l * r
                    }
                }
                a /= count; b /= count
                let varianceA = max(0, aa / count - a * a), varianceB = max(0, bb / count - b * b)
                let covariance = ab / count - a * b
                total += ((2 * a * b + 6.5025) * (2 * covariance + 58.5225)) / ((a * a + b * b + 6.5025) * (varianceA + varianceB + 58.5225))
                windows += 1
            }
        }
    }
    return total / Double(windows)
}
