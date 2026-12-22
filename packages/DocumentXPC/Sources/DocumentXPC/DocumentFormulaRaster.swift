import AppKit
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
        return image.isValid && fontSize.isFinite && (1...256).contains(fontSize)
            && ascent.isFinite && descent.isFinite && ascent >= 0 && descent >= 0
            && ascent + descent <= Double(image.size.height) + 1
    }

    public struct Presentation {
        public let image: CGImage
        public let size: CGSize
        public let ascent: CGFloat
        public let descent: CGFloat
    }

    public func presentation(fontSize: CGFloat, color: NSColor) -> Presentation? {
        guard isValid, fontSize.isFinite, (1...256).contains(fontSize), let mask = image.makeImage(),
              let canvas = CGContext(data: nil, width: mask.width, height: mask.height, bitsPerComponent: 8, bytesPerRow: mask.width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let rect = CGRect(x: 0, y: 0, width: mask.width, height: mask.height)
        canvas.clip(to: rect, mask: mask)
        canvas.setFillColor(color.cgColor)
        canvas.fill(rect)
        guard let pixels = canvas.makeImage() else { return nil }
        let scale = fontSize * 1.12 / CGFloat(self.fontSize)
        return Presentation(image: pixels, size: CGSize(width: image.size.width * scale, height: image.size.height * scale), ascent: CGFloat(ascent) * scale, descent: CGFloat(descent) * scale)
    }
}
