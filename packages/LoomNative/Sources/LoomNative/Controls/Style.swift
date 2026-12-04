import Cocoa
import IdentifiedEquatable

public struct ControlStyle: ValueEquatable {
    public var font: NSFont = .normal(.text)
    public var foregroundColor: NSColor = .text
    public var backgroundColor: NSColor = .clear
    public var borderColor: NSColor = presentation.colors.border
    public var grayTextColor: NSColor = presentation.colors.grayText
    public var textColor: NSColor = presentation.colors.text
    private var _highlightColor: NSColor?
    
    public var highlightColor:NSColor {
        return _highlightColor ?? presentation.colors.accent
    }
    
    public func highlight(image:CGImage) -> CGImage {
        let context = DrawingContext(size:image.backingSize, scale: System.backingScale, clear:true)
        context.withContext { ctx in
            ctx.clear(NSMakeRect(0, 0, image.backingSize.width, image.backingSize.height))
            let imageRect = NSMakeRect(0, 0, image.backingSize.width, image.backingSize.height)
            ctx.setFillColor(backgroundColor.cgColor)
            ctx.fill(imageRect)
            
            
            ctx.clip(to: imageRect, mask: image)
            ctx.setFillColor(highlightColor.cgColor)
            ctx.fill(imageRect)
        }
        return context.generateImage() ?? image
    }
    
    public init(font:NSFont? = nil, foregroundColor:NSColor? = nil,backgroundColor:NSColor? = nil, highlightColor:NSColor? = nil, borderColor: NSColor? = nil, grayTextColor: NSColor? = nil, textColor: NSColor? = nil) {
        
        if let font = font {
            self.font = font
        }
        if let foregroundColor = foregroundColor {
            self.foregroundColor = foregroundColor
        }
        if let backgroundColor = backgroundColor {
            self.backgroundColor = backgroundColor
        }
        if let borderColor = borderColor {
            self.borderColor = borderColor
        }
        if let textColor = textColor {
            self.textColor = textColor
        }
        if let grayTextColor = grayTextColor {
            self.grayTextColor = grayTextColor
        }
        _highlightColor = highlightColor
    }
}




extension ControlStyle {
    public func isValueEqual(to rhs: ControlStyle) -> Bool {
        let lhs = self
        return lhs.font == rhs.font && lhs.foregroundColor == rhs.foregroundColor && rhs.backgroundColor == lhs.backgroundColor
    }
}
