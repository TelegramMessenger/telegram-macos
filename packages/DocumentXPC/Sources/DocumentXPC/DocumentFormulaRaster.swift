import BoundedMemory
import DocumentRecords

public struct DocumentFormulaRaster: Codable {
    public let image: DocumentImagePreview
    public let fontSize: Double
    public let ascent: Double
    public let descent: Double

    public init(image: DocumentImagePreview, fontSize: Double, ascent: Double, descent: Double) {
        self.image = image
        self.fontSize = fontSize
        self.ascent = ascent
        self.descent = descent
    }

    public var isValid: Bool {
        DocumentFormulaMetrics.isValid(
            imageValid: image.isValid,
            imageHeight: Double(image.size.height),
            fontSize: fontSize,
            ascent: ascent,
            descent: descent
        )
    }

    public struct Presentation {
        public let image: CGImage
        public let size: CGSize
        public let ascent: CGFloat
        public let descent: CGFloat
    }

    public func presentation(fontSize: CGFloat, color: CGColor) -> Presentation? {
        guard isValid,
              let metrics = DocumentFormulaMetrics.presentationMetrics(
                  targetFontSize: Double(fontSize),
                  baseFontSize: self.fontSize,
                  imageWidth: Double(image.size.width),
                  imageHeight: Double(image.size.height),
                  ascent: ascent,
                  descent: descent
              ),
              let mask = image.makeImage(),
              let canvas = CGContext(data: nil, width: mask.width, height: mask.height, bitsPerComponent: 8, bytesPerRow: mask.width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let rect = CGRect(x: 0, y: 0, width: mask.width, height: mask.height)
        canvas.clip(to: rect, mask: mask)
        canvas.setFillColor(color)
        canvas.fill(rect)
        guard let pixels = canvas.makeImage() else { return nil }
        return Presentation(
            image: pixels,
            size: CGSize(width: metrics.width, height: metrics.height),
            ascent: CGFloat(metrics.ascent),
            descent: CGFloat(metrics.descent)
        )
    }
}
