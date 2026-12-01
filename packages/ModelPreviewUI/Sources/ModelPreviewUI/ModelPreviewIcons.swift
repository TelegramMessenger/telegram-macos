import Cocoa
import TGUIKit

enum ModelPreviewIcons {
    private static var cache: [String: CGImage] = [:]

    static func image(_ name: String, color: NSColor, pointSize: CGFloat) -> CGImage? {
        let scale = System.backingScale
        let key = "\(name)|\(color.description)|\(pointSize)|\(scale)"
        if let image = cache[key] {
            return image
        }
        guard #available(macOS 11.0, *) else {
            return nil
        }
        let configuration = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .regular)
        guard let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(configuration) else {
            return nil
        }
        let size = symbol.size
        let width = Int(ceil(size.width * scale)), height = Int(ceil(size.height * scale))
        guard width > 0, height > 0, let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return nil
        }
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        symbol.draw(in: rect)
        NSGraphicsContext.restoreGraphicsState()
        context.setBlendMode(.sourceIn)
        context.setFillColor(color.cgColor)
        context.fill(rect)
        let image = context.makeImage()
        cache[key] = image
        return image
    }
}
