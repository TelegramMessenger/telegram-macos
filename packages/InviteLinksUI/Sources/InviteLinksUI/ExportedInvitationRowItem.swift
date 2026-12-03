import Cocoa
import TGUIKit

public func inviteLinkMoreIcon(_ color: NSColor, size: CGFloat = 20) -> CGImage {
    return generateImage(NSMakeSize(size, size), contextGenerator: { size, ctx in
        let rect: NSRect = .init(origin: .zero, size: size)
        ctx.clear(rect)
        
        ctx.setFillColor(color.cgColor)
        ctx.fillEllipse(in: rect)
        
        let image = NSImage(named: "Icon_ChatActionsActive")!.precomposed()
        
        ctx.clip(to: rect, mask: image)
        ctx.clear(rect)
    })!
}
