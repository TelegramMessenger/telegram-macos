import Foundation

enum DesignReviewBlankGrid {
    static let steps = 24

    static func isBlank(width: Int, height: Int, bytesPerRow: Int, bytesPerPixel: Int, compareRange: Range<Int>, pixels: Data) -> Bool {
        guard width > 0, height > 0, bytesPerPixel > 0, bytesPerRow >= width * bytesPerPixel,
              compareRange.lowerBound >= 0, compareRange.upperBound <= bytesPerPixel, !compareRange.isEmpty,
              pixels.count >= (height - 1) * bytesPerRow + width * bytesPerPixel else {
            return false
        }
        let first = pixels[(pixels.startIndex + compareRange.lowerBound)..<(pixels.startIndex + compareRange.upperBound)]
        for row in 0..<steps {
            for column in 0..<steps {
                let x = (2 * column + 1) * width / (2 * steps)
                let y = (2 * row + 1) * height / (2 * steps)
                let offset = pixels.startIndex + y * bytesPerRow + x * bytesPerPixel
                if pixels[(offset + compareRange.lowerBound)..<(offset + compareRange.upperBound)] != first {
                    return false
                }
            }
        }
        return true
    }
}
