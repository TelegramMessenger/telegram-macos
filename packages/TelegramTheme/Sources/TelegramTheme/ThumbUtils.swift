import Cocoa
import ImageIO
import ImageDecodeXPC
import TGUIKit

public func capIcon(for text:NSAttributedString, size:NSSize = NSMakeSize(50, 50), cornerRadius:CGFloat = 4, background:NSColor = .border) -> CGImage? {
    return generateImage(size, contextGenerator: { (size, ctx) in
        ctx.clear(NSMakeRect(0, 0, size.width, size.height))
        ctx.round(size, cornerRadius)
        ctx.setFillColor(background.cgColor)
        ctx.fill(NSMakeRect(0, 0, size.width, size.height))
        
        let line = CTLineCreateWithAttributedString(text)
        
        let rect = CTLineGetBoundsWithOptions(line, [.excludeTypographicLeading])
        

        ctx.textMatrix = CGAffineTransform(scaleX: 1.0, y: 1.0)
        ctx.textPosition = NSMakePoint(floorToScreenPixels(System.backingScale, (size.width - rect.width)/2.0), floorToScreenPixels(System.backingScale, (size.height - rect.height)/2.0) + 6 )
        
        CTLineDraw(line, ctx)
        
    })
}

public let playerPlayThumb = generateImage(NSMakeSize(40.0,40.0), contextGenerator: { size, context in
    
    context.clear(NSMakeRect(0.0,0.0,size.width,size.height))
    
    let position:NSPoint = NSMakePoint(14.0, 10.0)
    context.move(to: position)
    context.addLine(to: NSMakePoint(position.x, position.y + 20.0))
    context.addLine(to: NSMakePoint(position.x + 15.0, position.y + 10.0 ))
    context.setFillColor(NSColor.white.cgColor)
    context.fillPath()
    
})!


public let stopFetchStreamableControl = generateImage(CGSize(width: 6, height: 6), contextGenerator: { size, context in
    context.clear(CGRect(origin: CGPoint(), size: size))
    context.round(size, 2)
    context.setFillColor(NSColor.white.cgColor)
    context.fill(NSMakeRect(0, 0, size.width, size.height))
})


public struct PreviewOptions: OptionSet {
    public var rawValue: UInt32
    
    public init(rawValue: UInt32) {
        self.rawValue = rawValue
    }
    
    public init() {
        self.rawValue = 0
    }
    
    public init(_ flags: PreviewOptions) {
        var rawValue: UInt32 = 0
        
        
        if flags.contains(PreviewOptions.file) {
            rawValue |= PreviewOptions.file.rawValue
        }
        
        if flags.contains(PreviewOptions.media) {
            rawValue |= PreviewOptions.media.rawValue
        }
        
        self.rawValue = rawValue
    }
    
    public static let media = PreviewOptions(rawValue: 1)
    public static let file = PreviewOptions(rawValue: 8)
}

private let senderOptionsHeaderImageExtensions: Set<String> = ["jpg", "jpeg", "jpe", "jfif", "png", "heic", "heif"]

private func senderOptionsHeaderImageSize(_ url: URL) -> NSSize? {
    guard !url.lastPathComponent.contains("@"), senderOptionsHeaderImageExtensions.contains(url.pathExtension.lowercased()) else {
        return nil
    }
    guard let source = remoteImageSourceCreateWithURL(url as CFURL, nil), remoteImageSourceGetCount(source) == 1, let type = remoteImageSourceGetType(source) as String?, ["public.jpeg", "public.heic", "public.heif", "public.png"].contains(type) else {
        return nil
    }
    guard let properties = remoteImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any], let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue, let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue, width > 0, height > 0 else {
        return nil
    }
    let dpiWidth = (properties[kCGImagePropertyDPIWidth] as? NSNumber)?.doubleValue
    let dpiHeight = (properties[kCGImagePropertyDPIHeight] as? NSNumber)?.doubleValue
    guard dpiWidth == nil || dpiWidth == 72, dpiHeight == nil || dpiHeight == 72 else {
        return nil
    }
    let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
    guard orientation >= 1 && orientation <= 8 else {
        return nil
    }
    return orientation >= 5 ? NSMakeSize(CGFloat(height), CGFloat(width)) : NSMakeSize(CGFloat(width), CGFloat(height))
}

public func takeSenderOptions(for urls:[URL]) -> [PreviewOptions] {
    var options:[PreviewOptions] = []
    for url in urls {
        let mime = MIMEType(url.path)
        
        if mime.hasPrefix("image") {
            if let size = senderOptionsHeaderImageSize(url) ?? NSImage(isolatedContentsOf: url)?.size {
                if size.width / 10 > size.height || size.height < 40 {
                    continue
                } else if size.height / 10 > size.width || size.width < 40 {
                    continue
                }
            } else {
                continue
            }
        }
        
        let media = mime.hasPrefix("image") || mime.hasSuffix("gif") || mime.hasPrefix("video/mp4") || mime.hasPrefix("video/mov") || mime.hasSuffix("m4v")

        if media {
            if !options.contains(.media) {
                options.append(.media)
            }
        } else {
            if !options.contains(.file) {
                options.append(.file)
            }
        }
        if mime == "image/webp" {
            options.removeAll(where: { $0 == .media })
        }
    }
    
    
    if options.isEmpty {
        options.append(.file)
    }
    
    return options
}
