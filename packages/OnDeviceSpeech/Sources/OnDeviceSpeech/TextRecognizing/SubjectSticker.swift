struct SubjectSticker {
    private static let radius = 10
    let width: Int
    let height: Int
    let inset: Int
    var canvasWidth: Int { width + 2 * inset }
    var canvasHeight: Int { height + 2 * inset }

    init(width: Int, height: Int, side: Int = 512, outline: Bool = false) {
        inset = outline ? Self.radius : 0
        let scale = Double(side - 2 * inset) / Double(max(1, width, height))
        self.width = max(1, Int((Double(width) * scale).rounded()))
        self.height = max(1, Int((Double(height) * scale).rounded()))
    }

    private static let offsetsByHalfWidth = Dictionary(grouping: -radius ... radius) { dy in
        Int(Double(radius * radius - dy * dy).squareRoot())
    }

    private static func widen(_ alpha: inout [UInt8]) {
        var previous: UInt8 = 0
        for x in alpha.indices {
            let current = alpha[x]
            let next = x + 1 < alpha.count ? alpha[x + 1] : 0
            alpha[x] = max(previous, current, next)
            previous = current
        }
    }

    static func outline(_ pixels: inout [UInt8], width: Int, height: Int, bytesPerRow: Int) {
        guard width > 0, height > 0, width <= bytesPerRow / 4, height <= pixels.count / bytesPerRow else { return }
        var dilated = [UInt8](repeating: 0, count: width * height)
        var alpha = [UInt8](repeating: 0, count: width)
        for y in 0 ..< height {
            for x in 0 ..< width { alpha[x] = pixels[y * bytesPerRow + x * 4 + 3] }
            guard alpha.contains(where: { $0 != 0 }) else { continue }
            for halfWidth in 0 ... radius {
                if halfWidth > 0 { widen(&alpha) }
                guard let rows = offsetsByHalfWidth[halfWidth] else { continue }
                for dy in rows where (0 ..< height).contains(y + dy) {
                    let start = (y + dy) * width
                    for x in 0 ..< width { dilated[start + x] = max(dilated[start + x], alpha[x]) }
                }
            }
        }
        for y in 0 ..< height {
            for x in 0 ..< width {
                let start = y * bytesPerRow + x * 4
                let border = (Int(dilated[y * width + x]) * (255 - Int(pixels[start + 3])) + 127) / 255
                guard border > 0 else { continue }
                for index in start ..< start + 4 {
                    pixels[index] = UInt8(clamping: Int(pixels[index]) + border)
                }
            }
        }
    }
}
