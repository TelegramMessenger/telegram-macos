import AppKit
import CoreText
import LoomUI
import LoomAppKit; import FoundationUtils
import TelegramTheme

public func optionsRateImage(rate: String, color: NSColor, isLarge: Bool) -> CGImage {
    let dimension: CGFloat = isLarge ? 30 : 24
    return LoomRaster.image(in: CGSize(width: dimension, height: dimension).bounds, scale: System.backingScale, flipped: true, space: deviceColorSpace, draw: { [size = CGSize(width: dimension, height: dimension)] context in
        context.clear(size.bounds)
        let imageName = isLarge ? "playspeed_30" : "playspeed_24"
        if let image = TelegramVectorIcons.named(imageName)?.precomposed(color) {
            context.draw(image, in: size.bounds)
        }

        let kern: CGFloat? = rate.count >= 3 ? (rate == "0.5x" ? -0.8 : -0.5) : nil
        let text = LoomCoreTextBackend.Label(rate, font: .semibold(isLarge ? 11 : 10), color: color, kern: kern)
        guard let layout = text.layout(width: size.width, lineLimit: 1, alignment: .natural, truncation: .middle),
              let line = layout.lines.first else { return }
        let lineSize = CGSize(width: layout.size.width, height: layout.lineHeight)
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        context.textPosition = size.bounds.focus(lineSize).origin.offsetBy(dx: 0, dy: isLarge ? 10 : 8)
        CTLineDraw(line, context)
    })!
}
