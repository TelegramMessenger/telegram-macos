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
        let colors = (0 ..< area).map { SIMD4(pixels[$0 * 4], pixels[$0 * 4 + 1], pixels[$0 * 4 + 2], pixels[$0 * 4 + 3]) }
        var output = [Float]()
        output.reserveCapacity(count)
        for color in blurRows(blurRows(colors, width: width), width: height) {
            for channel in 0 ..< 4 { output.append(color[channel]) }
        }
        return output
    }

    private func blurRows(_ pixels: [SIMD4<Float>], width: Int) -> [SIMD4<Float>] {
        let height = pixels.count / width
        var output = pixels
        var line = [SIMD4<Float>](repeating: .zero, count: width + radius * 2)
        for y in 0 ..< height {
            for x in line.indices { line[x] = pixels[y * width + min(width - 1, max(0, x - radius))] }
            for x in 0 ..< width {
                var sum = kernel[radius] * line[x + radius]
                for k in 0 ..< radius { sum += kernel[k] * (line[x + k] + line[x + radius * 2 - k]) }
                output[x * height + y] = sum
            }
        }
        return output
    }
}
