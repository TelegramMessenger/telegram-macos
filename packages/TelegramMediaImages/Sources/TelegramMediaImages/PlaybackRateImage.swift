import AppKit
import CoreText
import LoomUI
import TGUIKit

public func optionsRateImage(rate: String, color: NSColor, isLarge: Bool) -> CGImage {
    let dimension: CGFloat = isLarge ? 30 : 24
    return generateImage(CGSize(width: dimension, height: dimension), rotatedContext: { size, context in
        context.clear(size.bounds)
        let imageName = isLarge ? "playspeed_30" : "playspeed_24"
        if let image = NSImage(named: imageName)?.precomposed(color) {
            context.draw(image, in: size.bounds)
        }

        let text = NSMutableAttributedString(string: rate, font: .semibold(isLarge ? 11 : 10), textColor: color)
        if rate.count >= 3 {
            let kern: CGFloat = rate == "0.5x" ? -0.8 : -0.5
            text.addAttribute(.kern, value: kern as NSNumber, range: NSRange(location: 0, length: text.length))
        }

        guard let layout = TextSystem.shapeAttributedText(text, maxWidth: size.width, alignment: .natural, lineLimit: 1, truncation: .middle),
              let line = layout.lines.first else { return }
        let lineSize = CGSize(width: layout.size.width, height: layout.lineHeight)
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        context.textPosition = size.bounds.focus(lineSize).origin.offsetBy(dx: 0, dy: isLarge ? 10 : 8)
        CTLineDraw(line, context)
    })!
}
