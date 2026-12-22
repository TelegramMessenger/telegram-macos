import Foundation

public struct GaussianBlur: Sendable {
    public static let maximumSigma: Double = 64

    public let kernel: [Float]
    public var radius: Int { kernel.count / 2 }

    public init?(sigma: Double) {
        guard sigma > 0, sigma <= GaussianBlur.maximumSigma else { return nil }
        let radius = max(1, Int(ceil(sigma * 3)))
        let weights = (-radius ... radius).map { Float(exp(-Double($0 * $0) / (2 * sigma * sigma))) }
        let total = weights.reduce(0, +)
        kernel = weights.map { $0 / total }
    }

    public func apply(to pixels: [Float], width: Int, height: Int) -> [Float]? {
        guard width > 0, height > 0 else { return nil }
        let (area, areaOverflow) = width.multipliedReportingOverflow(by: height)
        let (count, countOverflow) = area.multipliedReportingOverflow(by: 4)
        guard !areaOverflow, !countOverflow, pixels.count == count else { return nil }
        let rows = convolve(pixels, width: width, height: height, step: 4, limit: width) { x, _ in x }
        return convolve(rows, width: width, height: height, step: width * 4, limit: height) { _, y in y }
    }

    private func convolve(_ pixels: [Float], width: Int, height: Int, step: Int, limit: Int, position: (Int, Int) -> Int) -> [Float] {
        var output = [Float](repeating: 0, count: pixels.count)
        for y in 0 ..< height {
            for x in 0 ..< width {
                let current = position(x, y)
                for channel in 0 ..< 4 {
                    let index = (y * width + x) * 4 + channel
                    var sum: Float = 0
                    for k in 0 ..< kernel.count {
                        let sample = min(limit - 1, max(0, current + k - radius))
                        sum += kernel[k] * pixels[index + (sample - current) * step]
                    }
                    output[index] = sum
                }
            }
        }
        return output
    }
}
