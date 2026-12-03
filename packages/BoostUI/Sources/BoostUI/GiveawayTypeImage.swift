import Cocoa
import TGUIKit
import TelegramTheme
import ColorPalette

public func generateGiveawayTypeImage(_ image: NSImage, colorIndex: Int) -> CGImage {
    
   let random_colors = theme.colors.peerColors(colorIndex)
   return generateImage(NSMakeSize(35, 35), contextGenerator: { (size, ctx) in
       ctx.clear(NSMakeRect(0, 0, size.width, size.height))
       
       ctx.round(size, size.height / 2)
       
       var locations: [CGFloat] = [1.0, 0.2];
       let colorSpace = deviceColorSpace
       let gradient = CGGradient(colorsSpace: colorSpace, colors: NSArray(array: [random_colors.top.cgColor, random_colors.bottom.cgColor]), locations: &locations)!
       
       ctx.drawLinearGradient(gradient, start: CGPoint(), end: CGPoint(x: 0.0, y: size.height), options: CGGradientDrawingOptions())
       
       ctx.setBlendMode(.normal)
       
       let icon = image.precomposed(.white, flipVertical: true)
       let iconSize = icon.backingSize
       let rect = NSMakeRect((size.width - iconSize.width)/2, (size.height - iconSize.height)/2, iconSize.width, iconSize.height)
       ctx.draw(icon, in: rect)
       
   })!
}
