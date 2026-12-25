import DocumentRecords
import Foundation

public struct DocumentFormulaColor {
    public let red: Double
    public let green: Double
    public let blue: Double
    public let alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }
}

public struct DocumentFormulaRaster: Codable {
    public static let defaultFontSize: Double = 20
    public static let renderScale: CGFloat = 2
    public static func fits(_ size: CGSize) -> Bool { size.width <= 2048 && size.height <= 1024 }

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
        public let width: Double
        public let height: Double
        public let ascent: Double
        public let descent: Double
    }

    public func presentation(fontSize: Double, color: DocumentFormulaColor) -> Presentation? {
        guard isValid, fontSize.isFinite, (1...256).contains(fontSize), [color.red, color.green, color.blue, color.alpha].allSatisfy({ $0.isFinite && (0 ... 1).contains($0) }) else { return nil }
        let source = [UInt8](image.data)
        var bytes = [UInt8](repeating: 0, count: source.count)
        func byte(_ value: Double) -> UInt32 { UInt32((value * 255).rounded()) }
        let channels = (byte(color.red), byte(color.green), byte(color.blue), byte(color.alpha))
        for offset in stride(from: 0, to: source.count, by: 4) {
            let coverage = UInt32(source[offset + 3]) * channels.3
            bytes[offset] = UInt8((channels.0 * coverage + 32512) / 65025)
            bytes[offset + 1] = UInt8((channels.1 * coverage + 32512) / 65025)
            bytes[offset + 2] = UInt8((channels.2 * coverage + 32512) / 65025)
            bytes[offset + 3] = UInt8((coverage + 127) / 255)
        }
        let scale = fontSize * 1.12 / self.fontSize
        let rendered = DocumentImagePreview(data: Data(bytes), width: image.width, height: image.height, size: image.size)
        return Presentation(image: rendered, width: Double(image.size.width) * scale, height: Double(image.size.height) * scale, ascent: ascent * scale, descent: descent * scale)
    }
}
