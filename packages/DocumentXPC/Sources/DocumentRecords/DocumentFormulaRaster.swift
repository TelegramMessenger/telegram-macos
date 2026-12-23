import Foundation

public struct DocumentFormulaRaster: Codable {
    public struct TintedPresentation {
        public let image: DocumentImagePreview
        public let size: CGSize
        public let ascent: Double
        public let descent: Double

        public init(image: DocumentImagePreview, size: CGSize, ascent: Double, descent: Double) {
            self.image = image
            self.size = size
            self.ascent = ascent
            self.descent = descent
        }
    }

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

    public func tintedPresentation(fontSize: Double, red: Double, green: Double, blue: Double, alpha: Double) -> TintedPresentation? {
        guard isValid, fontSize.isFinite, (1...256).contains(fontSize),
              red.isFinite, green.isFinite, blue.isFinite, alpha.isFinite else { return nil }
        let clampedR = min(1, max(0, red))
        let clampedG = min(1, max(0, green))
        let clampedB = min(1, max(0, blue))
        let clampedA = min(1, max(0, alpha))
        var redTable = [UInt8](repeating: 0, count: 256)
        var greenTable = [UInt8](repeating: 0, count: 256)
        var blueTable = [UInt8](repeating: 0, count: 256)
        var alphaTable = [UInt8](repeating: 0, count: 256)
        for mask in 1..<256 {
            let coverage = Double(mask) * clampedA
            let outAlpha = UInt8(coverage.rounded())
            alphaTable[mask] = outAlpha
            redTable[mask] = min(outAlpha, UInt8((coverage * clampedR).rounded()))
            greenTable[mask] = min(outAlpha, UInt8((coverage * clampedG).rounded()))
            blueTable[mask] = min(outAlpha, UInt8((coverage * clampedB).rounded()))
        }
        let source = Array(image.data)
        var output = [UInt8](repeating: 0, count: source.count)
        var offset = 0
        while offset + 3 < source.count {
            let mask = Int(source[offset + 3])
            if mask != 0 {
                output[offset] = redTable[mask]
                output[offset + 1] = greenTable[mask]
                output[offset + 2] = blueTable[mask]
                output[offset + 3] = alphaTable[mask]
            }
            offset += 4
        }
        let scale = fontSize * 1.12 / self.fontSize
        let scaledSize = CGSize(
            width: CGFloat(Double(image.size.width) * scale),
            height: CGFloat(Double(image.size.height) * scale)
        )
        let preview = DocumentImagePreview(data: Data(output), width: image.width, height: image.height, size: image.size)
        guard preview.isValid else { return nil }
        return TintedPresentation(image: preview, size: scaledSize, ascent: ascent * scale, descent: descent * scale)
    }
}
