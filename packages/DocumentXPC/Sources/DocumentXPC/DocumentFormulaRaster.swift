import DocumentRecords
import Foundation

public typealias DocumentFormulaColor = (red: Double, green: Double, blue: Double, alpha: Double)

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
        public let image: DocumentImagePreview
        public let size: CGSize
        public let ascent: CGFloat
        public let descent: CGFloat
    }

    public func presentation(fontSize: CGFloat, color: DocumentFormulaColor) -> Presentation? {
        guard isValid, fontSize.isFinite, (1...256).contains(fontSize), [color.red, color.green, color.blue, color.alpha].allSatisfy({ $0.isFinite && (0 ... 1).contains($0) }) else { return nil }
        let source = [UInt8](image.data)
        var bytes = [UInt8](repeating: 0, count: source.count)
        func byte(_ value: Double) -> UInt32 { UInt32((max(0, min(1, value)) * 255).rounded()) }
        let channels = (byte(color.red), byte(color.green), byte(color.blue), byte(color.alpha))
        for offset in stride(from: 0, to: source.count, by: 4) {
            let coverage = UInt32(source[offset + 3]) * channels.3
            bytes[offset] = UInt8((channels.0 * coverage + 32512) / 65025)
            bytes[offset + 1] = UInt8((channels.1 * coverage + 32512) / 65025)
            bytes[offset + 2] = UInt8((channels.2 * coverage + 32512) / 65025)
            bytes[offset + 3] = UInt8((coverage + 127) / 255)
        }
        let scale = fontSize * 1.12 / CGFloat(self.fontSize)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let rendered = DocumentImagePreview(data: Data(bytes), width: image.width, height: image.height, size: image.size)
        return Presentation(image: rendered, size: size, ascent: CGFloat(ascent) * scale, descent: CGFloat(descent) * scale)
    }
}
