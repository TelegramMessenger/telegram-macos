import Cocoa

public enum AIAssistantArtwork {
    public static func dictatorLogo(size: CGFloat) -> CGImage? {
        guard let url = Bundle.module.url(forResource: "DictatorLogo", withExtension: "png"), let logo = NSImage(contentsOf: url)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return nil
        }
        let pixel = Int(size * 2)
        guard let context = CGContext(data: nil, width: pixel, height: pixel, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return nil
        }
        context.interpolationQuality = .high
        context.draw(logo, in: CGRect(x: 0, y: 0, width: pixel, height: pixel))
        return context.makeImage()
    }

    public static func monochromeMark(size: CGFloat) -> CGImage? {
        guard let url = Bundle.module.url(forResource: "DictatorLogo", withExtension: "png"),
              let logo = NSImage(contentsOf: url)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return nil
        }
        let side = logo.width
        let space = CGColorSpaceCreateDeviceRGB()
        let info = CGImageAlphaInfo.premultipliedLast.rawValue
        guard let source = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: space, bitmapInfo: info) else {
            return nil
        }
        source.draw(logo, in: CGRect(x: 0, y: 0, width: side, height: side))
        guard let sourceData = source.data else {
            return nil
        }
        let count = side * side
        let pixels = sourceData.bindMemory(to: UInt8.self, capacity: count * 4)
        var mark = [UInt8](repeating: 0, count: count * 4)
        for index in 0 ..< count {
            let red = Int(pixels[index * 4])
            let blue = Int(pixels[index * 4 + 2])
            let coverage = min(255, max(0, (blue - red) * 2))
            let shade = 255 - min(70, max(0, red - 40) / 2)
            let value = UInt8(shade * coverage / 255)
            mark[index * 4] = value
            mark[index * 4 + 1] = value
            mark[index * 4 + 2] = value
            mark[index * 4 + 3] = UInt8(coverage)
        }
        guard let provider = CGDataProvider(data: Data(mark) as CFData),
              let glyph = CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4, space: space,
                                  bitmapInfo: CGBitmapInfo(rawValue: info), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else {
            return nil
        }
        let pixel = Int(size * 2)
        guard let context = CGContext(data: nil, width: pixel, height: pixel, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: info) else {
            return nil
        }
        context.interpolationQuality = .high
        let rect = CGRect(x: 0, y: 0, width: pixel, height: pixel)
        context.addEllipse(in: rect)
        context.clip()
        let colors = [NSColor(white: 0.16, alpha: 1).cgColor, NSColor(white: 0.03, alpha: 1).cgColor]
        if let gradient = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: [0, 1]) {
            context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: CGFloat(pixel)), end: CGPoint(x: 0, y: 0), options: [])
        }
        let inset = CGFloat(pixel) * -0.02
        context.draw(glyph, in: rect.insetBy(dx: inset, dy: inset))
        return context.makeImage()
    }

    public static func badge(size: CGFloat, cornerRadius: CGFloat? = nil) -> CGImage? {
        let pixel = Int(size * 2)
        guard let context = CGContext(data: nil, width: pixel, height: pixel, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return nil
        }
        context.scaleBy(x: 2, y: 2)
        let rect = CGRect(x: 0, y: 0, width: size, height: size)
        let radius = cornerRadius ?? size / 2
        context.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
        context.clip()
        let colors = [NSColor(red: 0.42, green: 0.36, blue: 0.98, alpha: 1).cgColor, NSColor(red: 0.85, green: 0.33, blue: 0.86, alpha: 1).cgColor, NSColor(red: 1.0, green: 0.55, blue: 0.38, alpha: 1).cgColor] as CFArray
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 0.6, 1]) {
            context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: size), end: CGPoint(x: size, y: 0), options: [])
        }
        if #available(macOS 11.0, *), let symbol = NSImage(systemSymbolName: "sparkles", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: size * 0.5, weight: .semibold)) {
            let tinted = NSImage(size: symbol.size, flipped: false) { bounds in
                symbol.draw(in: bounds)
                NSColor.white.set()
                bounds.fill(using: .sourceAtop)
                return true
            }
            if let image = tinted.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                let width = symbol.size.width, height = symbol.size.height
                context.draw(image, in: CGRect(x: (size - width) / 2, y: (size - height) / 2, width: width, height: height))
            }
        }
        return context.makeImage()
    }
}
