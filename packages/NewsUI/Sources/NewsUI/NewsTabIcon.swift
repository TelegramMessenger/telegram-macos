import Cocoa
import TGUIKit

public func newsTabIcon(_ color: NSColor) -> CGImage {
    return generateImage(NSMakeSize(48, 32), rotatedContext: { size, ctx in
        ctx.clear(CGRect(origin: CGPoint(), size: size))

        ctx.setFillColor(color.cgColor)
        ctx.addPath(CGPath(roundedRect: NSMakeRect(10, 10, 4, 17), cornerWidth: 2, cornerHeight: 2, transform: nil))
        ctx.addPath(CGPath(roundedRect: NSMakeRect(15.5, 5, 22.5, 22), cornerWidth: 4, cornerHeight: 4, transform: nil))
        ctx.fillPath()

        ctx.setBlendMode(.clear)
        let cutouts: [NSRect] = [
            NSMakeRect(18.5, 8.5, 7, 6.5),
            NSMakeRect(27.5, 8.5, 7.5, 2),
            NSMakeRect(27.5, 13, 7.5, 2),
            NSMakeRect(18.5, 18, 16.5, 2),
            NSMakeRect(18.5, 22, 16.5, 2)
        ]
        for rect in cutouts {
            let radius = min(1.5, rect.height / 2)
            ctx.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
        }
        ctx.fillPath()
        ctx.setBlendMode(.normal)
    })!
}
