import AppKit
import CoreText
import LoomUI

final class SidebarFolderDropArtwork {
    let selected: Bool
    private let icons: () -> (CGImage, CGImage, CGImage)
    private let badge: CGImage?
    private let drawable: NSAttributedString
    private let layout: LoomHostTextLayout
    private let width: CGFloat
    private let alternateColor: NSColor
    private var cached: [(CGImage?, CGImage?, CGImage?)]?

    init(selected: Bool, icons: @escaping () -> (CGImage, CGImage, CGImage), badge: CGImage?, drawable: NSAttributedString,
         layout: LoomHostTextLayout, width: CGFloat, alternateColor: NSColor) {
        self.selected = selected
        self.icons = icons
        self.badge = badge
        self.drawable = drawable
        self.layout = layout
        self.width = width
        self.alternateColor = alternateColor
    }

    func images(title: () -> CGImage?) -> [(CGImage?, CGImage?, CGImage?)] {
        if let cached { return cached }
        guard let title = title() else { return [] }
        let alternate = Self.recoloredTitle(drawable, layout: layout, width: width, color: alternateColor, snapshot: title)
        guard let alternate else { return [] }
        let icons = self.icons()
        let images: [(CGImage?, CGImage?, CGImage?)] = [
            (icons.0, icons.1, icons.2),
            (badge, badge, badge),
            selected ? (alternate, title, alternate) : (title, alternate, title)
        ]
        cached = images
        return images
    }

    static func recoloredTitle(_ drawable: NSAttributedString, layout: LoomHostTextLayout, width: CGFloat, color: NSColor, snapshot: CGImage) -> CGImage? {
        guard layout.size.width > 0, layout.size.height > 0, snapshot.width > 0, snapshot.height > 0 else { return nil }
        let alternate = NSMutableAttributedString(attributedString: drawable)
        drawable.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: drawable.length)) { value, range, _ in
            if let value = value as? NSColor, value.alphaComponent > 0 {
                alternate.addAttribute(.foregroundColor, value: color, range: range)
            }
        }
        let shape = TextSystem.shapeAttributedParagraph(alternate, width: width)
        guard shape.lines.count == layout.lines.count, shape.size.width <= layout.size.width, shape.size.height <= layout.size.height,
              let context = CGContext(data: nil, width: snapshot.width, height: snapshot.height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: snapshot.colorSpace ?? CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let bounds = CGRect(origin: .zero, size: layout.size)
        context.scaleBy(x: CGFloat(snapshot.width) / layout.size.width, y: CGFloat(snapshot.height) / layout.size.height)
        context.translateBy(x: 0, y: layout.size.height)
        context.scaleBy(x: 1, y: -1)
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        for (line, origin) in zip(shape.lines, layout.origins) {
            context.textPosition = origin
            CTLineDraw(line.line, context)
        }
        for emoji in layout.emojis {
            context.saveGState()
            context.clip(to: emoji.rect)
            context.clear(bounds)
            context.translateBy(x: 0, y: layout.size.height)
            context.scaleBy(x: 1, y: -1)
            context.draw(snapshot, in: bounds)
            context.restoreGState()
        }
        return context.makeImage()
    }
}
