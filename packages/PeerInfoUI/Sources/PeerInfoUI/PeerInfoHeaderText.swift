import Cocoa
import TGUIKit
import LoomUI

final class PeerInfoHeaderText {
    let text: NSAttributedString
    let layout: LoomHostTextLayout?

    init(_ text: NSAttributedString, width: CGFloat = .greatestFiniteMagnitude, color: NSColor? = nil,
         font: NSFont? = nil, alignment: TextSystem.AttributedTextAlignment = .natural, lineLimit: Int = 1,
         topicBackground: NSColor? = nil) {
        if color != nil || font != nil {
            let formatted = NSMutableAttributedString(attributedString: text)
            if let color { formatted.addAttribute(.foregroundColor, value: color, range: formatted.range) }
            if let font { formatted.addAttribute(.font, value: font, range: formatted.range) }
            self.text = formatted
        } else {
            self.text = text
        }
        let shaped = TextSystem.shapeAttributedText(self.text, maxWidth: width, alignment: alignment, lineLimit: lineLimit)
        if let topicBackground, let shaped, let line = shaped.lines.first, let origin = shaped.origins.first {
            let pillHeight = shaped.lineHeight + 5
            let size = CGSize(width: shaped.size.width + 20, height: origin.y - 3 + pillHeight)
            let bounds = CGRect(x: 0, y: 0, width: size.width, height: pillHeight)
            let image = generateTextBlockImage(color: topicBackground, rects: [bounds], outerRadius: pillHeight / 2, innerRadius: .cornerRadius)
            let artworkCost = image.map { $0.bytesPerRow * $0.height } ?? 0
            let decoration = LoomHostTextDecoration(bounds: bounds, cost: artworkCost) { context, pass, drawGlyphs in
                if case .full = pass, let image { context.draw(image, in: bounds) }
                drawGlyphs()
            }
            let pen = CGPoint(x: CTLineGetPenOffsetForFlush(line, 0.5, size.width), y: origin.y + 2)
            self.layout = LoomHostTextLayout(lines: [line], origins: [pen], size: size, lineHeight: shaped.lineHeight,
                                             string: self.text, paletteIdentity: 0, supported: true, decoration: decoration)
        } else {
            self.layout = shaped
        }
    }

    var size: NSSize { layout?.size ?? .zero }

    func recolored(_ color: NSColor) -> PeerInfoHeaderText {
        PeerInfoHeaderText(text, width: size.width + 1, color: color)
    }
}
