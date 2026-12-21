import Cocoa
import ImageIO
import ImageDecodeXPC
import LoomAppKit; import FoundationUtils; import Colors

public let playerPlayThumb = ThemeGlyph.play.precomposed(.white)

public enum PreviewOptions: UInt32 {
    case media = 1
    case file = 8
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
        let isImage = mime.hasPrefix("image")
        if isImage {
            guard let size = senderOptionsHeaderImageSize(url) ?? NSImage(isolatedContentsOf: url)?.size else {
                continue
            }
            if size.width / 10 > size.height || size.height < 40 || size.height / 10 > size.width || size.width < 40 {
                continue
            }
            if mime == "image/webp" {
                options.removeAll(where: { $0 == .media })
                continue
            }
        }

        let media = isImage || mime.hasSuffix("gif") || mime.hasPrefix("video/mp4") || mime.hasPrefix("video/mov") || mime.hasSuffix("m4v")
        let option: PreviewOptions = media ? .media : .file
        if !options.contains(option) {
            options.append(option)
        }
    }

    if options.isEmpty {
        options.append(.file)
    }
    
    return options
}
