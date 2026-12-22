import AppKit
import ImageIO
import PlatformServices

private final class MacImage: PlatformImageStorage {
    let image: CGImage
    var identity: AnyObject { image }

    init(_ image: CGImage) { self.image = image }

    func pixels() -> PlatformPixels? { pixels(width: image.width, height: image.height, colorSpace: nil) }

    func pixels(width: Int, height: Int, colorSpace: PlatformColorSpace?) -> PlatformPixels? {
        let native = image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil }
        let spaces = colorSpace.map { [$0.cgColorSpace] } ?? [native, CGColorSpace(name: CGColorSpace.sRGB)]
        return spaces.lazy.compactMap { $0 }.compactMap { self.pixels(width: width, height: height, space: $0) }.first
    }

    private func pixels(width: Int, height: Int, space: CGColorSpace) -> PlatformPixels? {
        guard let portable = PlatformColorSpace(space),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setBlendMode(.copy)
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return (context.makeImage()?.dataProvider?.data).map { PlatformPixels(premultipliedRGBA: $0 as Data, colorSpace: portable) }
    }
}

public extension PlatformImage {
    init(_ image: CGImage, scale: CGFloat = 1) {
        self.init(width: image.width, height: image.height, scale: scale, storage: MacImage(image))
    }

    init(_ image: NSImage) {
        guard let native = image.cgImage(forProposedRect: nil, context: nil, hints: nil), image.size.width > 0 else { self = .empty; return }
        self.init(native, scale: CGFloat(native.width) / image.size.width)
    }

    var nsImage: NSImage { cgImage.map { NSImage(cgImage: $0, size: size) } ?? NSImage(size: size) }

    var cgImage: CGImage? {
        if let native = storage as? MacImage { return native.image }
        guard let pixels, pixels.premultipliedRGBA.count == width * height * 4, let space = pixels.colorSpace.cgColorSpace, space.model == .rgb,
              let provider = CGDataProvider(data: pixels.premultipliedRGBA as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider,
                       decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}

private func nativeCGImage(_ image: Any) -> CGImage? {
    guard CFGetTypeID(image as CFTypeRef) == CGImage.typeID else { return nil }
    return (image as! CGImage)
}

extension MacWorkspace {
    func writeJPEG(_ image: Any, to url: URL, quality: Double) -> Bool {
        guard let bitmap = nativeCGImage(image), let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil) else { return false }
        CGImageDestinationAddImage(destination, bitmap, [kCGImageDestinationLossyCompressionQuality as String: quality] as CFDictionary)
        return CGImageDestinationFinalize(destination)
    }
}

extension MacPasteboard {
    func writeImage(_ image: Any) -> Bool {
        guard let bitmap = nativeCGImage(image) else { return false }
        return write(fileURLs: [], images: [PlatformImage(bitmap)])
    }
}
