import Cocoa
import TGUIKit
extension NSImage {
    func referencePrecomposed(_ color:NSColor? = nil, bottomColor: NSColor? = nil, flipVertical:Bool = false, flipHorizontal:Bool = false, scale: CGFloat = System.backingScale, zoom: CGFloat = 1) -> CGImage {
        
        let drawContext:DrawingContext = DrawingContext(size: NSMakeSize(size.width * zoom, size.height * zoom), scale: scale, clear: true)
        
        if zoom != 1 {
            var bp = 0
            bp += 1
        }
        
        
        let make:(CGContext) -> Void = { [weak self] ctx in
            
            guard let image = self else { return }
            
            let rect = NSMakeRect(0, 0, drawContext.size.width * zoom, drawContext.size.height * zoom)
            ctx.interpolationQuality = .high
            ctx.clear(rect)
            
            var imageRect:CGRect = NSMakeRect(0, 0, image.size.width * zoom, image.size.height * zoom)

            let cimage = image.cgImage(forProposedRect: &imageRect, context: nil, hints: nil)
            
            if let color = color {
                ctx.clip(to: rect, mask: cimage!)
                if let bottomColor = bottomColor {
                    let colors = [color, bottomColor]
                    let rect = NSMakeRect(0, 0, rect.width, rect.height)
                    let gradient = CGGradient.evenlySpaced(Array(colors.reversed()))!
                    ctx.drawLinearGradient(gradient, start: CGPoint(x: 0.0, y: 0.0), end: CGPoint(x: 0.0, y: rect.height), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
                } else {
                    ctx.setFillColor(color.cgColor)
                    ctx.fill(rect)
                }
             
            } else {
                ctx.draw(cimage!, in: imageRect)
            }

        }
        
        drawContext.withFlippedContext(horizontal: flipHorizontal, vertical: flipVertical, make)

        return drawContext.generateImage()!
    }
}
