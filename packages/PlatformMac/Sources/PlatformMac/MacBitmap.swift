import AppKit
import PlatformServices

public struct MacBitmap: PlatformBitmap {
    let image: CGImage

    public init(_ image: CGImage) { self.image = image }

    public var width: Int { image.width }
    public var height: Int { image.height }

    public func pixels() -> PlatformPixels? {
        guard width > 0, height > 0, width <= Int.max / 4 / height,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = context.data else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return PlatformPixels(width: width, height: height, premultipliedSRGBA8: Data(bytes: data, count: width * height * 4))
    }
}

public extension PlatformBitmap {
    var nativeBitmap: CGImage? {
        if let native = self as? MacBitmap { return native.image }
        guard let pixels = pixels(), let space = CGColorSpace(name: CGColorSpace.sRGB),
              let provider = CGDataProvider(data: pixels.premultipliedSRGBA8 as CFData) else { return nil }
        return CGImage(width: pixels.width, height: pixels.height, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: pixels.width * 4, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}

public extension PlatformWorkspace {
    func iconImage(forFile path: String, pixelSize: CGSize) -> CGImage? {
        iconBitmap(forFile: path, pixelSize: pixelSize)?.nativeBitmap
    }

    func iconImage(forFileExtension ext: String, pixelSize: CGSize) -> CGImage? {
        iconBitmap(forFileExtension: ext, pixelSize: pixelSize)?.nativeBitmap
    }
}
