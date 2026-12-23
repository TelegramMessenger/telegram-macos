import BoundedMemory
import DocumentRecords
import Foundation

extension DocumentFormulaRaster {
    public struct Presentation {
        public let image: CGImage
        public let size: CGSize
        public let ascent: CGFloat
        public let descent: CGFloat
    }

    public func presentation(fontSize: CGFloat, color: CGColor) -> Presentation? {
        let resolved = color.converted(to: CGColorSpaceCreateDeviceRGB(), intent: .defaultIntent, options: nil) ?? color
        guard let components = resolved.components, !components.isEmpty else { return nil }
        let red: Double
        let green: Double
        let blue: Double
        let alpha: Double
        if components.count >= 4 {
            red = Double(components[0])
            green = Double(components[1])
            blue = Double(components[2])
            alpha = Double(components[3])
        } else if components.count == 3 {
            red = Double(components[0])
            green = Double(components[1])
            blue = Double(components[2])
            alpha = Double(resolved.alpha)
        } else if components.count == 2 {
            let gray = Double(components[0])
            red = gray
            green = gray
            blue = gray
            alpha = Double(components[1])
        } else {
            let gray = Double(components[0])
            red = gray
            green = gray
            blue = gray
            alpha = Double(resolved.alpha)
        }
        guard let tinted = tintedPresentation(fontSize: Double(fontSize), red: red, green: green, blue: blue, alpha: alpha),
              let pixels = tinted.image.makeImage() else { return nil }
        return Presentation(image: pixels, size: tinted.size, ascent: CGFloat(tinted.ascent), descent: CGFloat(tinted.descent))
    }
}
