import Accelerate
import AppKit
import ImageIO
import PlatformServices

extension MacPlatform: PlatformBoxBlurring {
    public func boxBlurredImage<Image: AnyObject>(_ nativeImage: Image, boxSize: UInt32, iterations: Int) -> Image? {
        guard #available(macOS 10.15, *), boxSize % 2 == 1, iterations > 0,
              CFGetTypeID(nativeImage) == CGImage.typeID else { return nil }
        let image = nativeImage as! CGImage
        guard image.bitsPerComponent == 8, image.bitsPerPixel == 32, let colorSpace = image.colorSpace,
              let format = vImage_CGImageFormat(bitsPerComponent: image.bitsPerComponent, bitsPerPixel: 32, colorSpace: colorSpace, bitmapInfo: image.bitmapInfo, renderingIntent: image.renderingIntent),
              var source = try? vImage_Buffer(cgImage: image, format: format) else { return nil }
        defer { source.free() }
        guard var target = try? vImage_Buffer(width: Int(source.width), height: Int(source.height), bitsPerPixel: format.bitsPerPixel) else { return nil }
        defer { target.free() }
        for _ in 0 ..< iterations {
            guard vImageBoxConvolve_ARGB8888(&source, &target, nil, 0, 0, boxSize, boxSize, nil, vImage_Flags(kvImageEdgeExtend)) == kvImageNoError else { return nil }
            swap(&source, &target)
        }
        return (try? source.createCGImage(format: format)) as? Image
    }
}

struct MacBitmapRepresentation {
    private let bitmap: NSBitmapImageRep

    init?(_ image: PlatformImage) {
        guard let native = image.cgImage else { return nil }
        bitmap = NSBitmapImageRep(cgImage: native)
    }

    var png: Data? { bitmap.representation(using: .png, properties: [:]) }
    var tiff: Data? { bitmap.tiffRepresentation }
}

private final class MacImage: PlatformImageStorage {
    let image: CGImage
    var identity: AnyObject { image }

    init(_ image: CGImage) { self.image = image }

    var hasFloatingPointComponents: Bool { image.bitmapInfo.contains(.floatComponents) }

    func eightBitChannels() -> PlatformImage? {
        guard image.bitsPerComponent > 8, !hasFloatingPointComponents else { return nil }
        let space = (image.colorSpace?.model == .rgb ? image.colorSpace : nil) ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return context.makeImage().map { PlatformImage($0) }
    }

    func blackOverlay(opacity: CGFloat, asMask: Bool) -> PlatformImage? {
        let space = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: image.bitsPerComponent, bytesPerRow: 0, space: space, bitmapInfo: image.bitmapInfo.rawValue) else { return nil }
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.clear(bounds)
        if asMask {
            context.setFillColor(PlatformColor(red: 0, green: 0, blue: 0, alpha: 1).cgColor)
            context.fill(bounds)
            context.clip(to: bounds, mask: image)
            context.clear(bounds)
        } else {
            context.draw(image, in: bounds)
        }
        context.setFillColor(PlatformColor(red: 0, green: 0, blue: 0, alpha: opacity).cgColor)
        context.fill(bounds)
        return context.makeImage().map { PlatformImage($0) }
    }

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

public extension MacPlatform {
    static func rasterRows(of image: CGImage, in rect: CGRect, width: Int, height: Int, channels: Int, scale: CGFloat = 1, space: CGColorSpace, alpha: CGImageAlphaInfo) -> [UInt8]? {
        let row = width.multipliedReportingOverflow(by: channels)
        guard width > 0, height > 0, (channels == 1 || channels == 4), scale.isFinite, scale > 0, !row.overflow,
              !row.partialValue.multipliedReportingOverflow(by: height).overflow else { return nil }
        let rowLength = row.partialValue
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: rowLength, space: space, bitmapInfo: alpha.rawValue), context.height == height else {
            return nil
        }
        context.clear(CGRect(x: 0, y: 0, width: width, height: height))
        context.scaleBy(x: scale, y: scale)
        context.draw(image, in: rect)
        let rowBytes = context.bytesPerRow
        let count = rowBytes.multipliedReportingOverflow(by: height)
        guard let data = context.data, rowBytes >= rowLength, !count.overflow else { return nil }
        let source = [UInt8](Data(bytes: data, count: count.partialValue))
        if rowBytes == rowLength {
            return source
        }
        var packed = [UInt8](repeating: 0, count: rowLength * height)
        for row in 0 ..< height {
            packed[row * rowLength ..< (row + 1) * rowLength] = source[row * rowBytes ..< row * rowBytes + rowLength]
        }
        return packed
    }

    static var compressJPEG: ((CGImage, Int32) -> Data?)?

    func tiffData(_ nativeImage: AnyObject) -> Data? { imageData(nativeImage, typeIdentifier: "public.tiff") }
    func pngData(_ nativeImage: AnyObject) -> Data? { imageData(nativeImage, typeIdentifier: "public.png") }

    func image(_ nativeImage: AnyObject) -> PlatformImage? {
        guard CFGetTypeID(nativeImage) == CGImage.typeID else { return nil }
        return PlatformImage(nativeImage as! CGImage)
    }

    func imageData(_ nativeImage: AnyObject, typeIdentifier: String) -> Data? { imageData(nativeImage, typeIdentifier: typeIdentifier, options: nil) }

    private func imageData(_ nativeImage: AnyObject, typeIdentifier: String, options: CFDictionary?) -> Data? {
        guard CFGetTypeID(nativeImage) == CGImage.typeID else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data as CFMutableData, typeIdentifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, nativeImage as! CGImage, options)
        guard CGImageDestinationFinalize(destination), data.length > 0 else { return nil }
        return data as Data
    }

    func jpegData(_ nativeImage: AnyObject, quality: Float) -> Data? {
        guard CFGetTypeID(nativeImage) == CGImage.typeID else { return nil }
        if let result = MacPlatform.compressJPEG?(nativeImage as! CGImage, Int32(quality * 100.0)) { return result }
        return imageData(nativeImage, typeIdentifier: "public.jpeg", options: [kCGImageDestinationLossyCompressionQuality: quality as NSNumber] as CFDictionary)
    }

    func jpegData(_ nativeImage: AnyObject, quality: Float, preservingColorProfile: Bool) -> Data? {
        guard preservingColorProfile else { return jpegData(nativeImage, quality: quality) }
        return imageData(nativeImage, typeIdentifier: "public.jpeg", options: [kCGImageDestinationLossyCompressionQuality: quality as NSNumber] as CFDictionary)
    }

    func jpegThumbnail(_ nativeImage: AnyObject, maximumPixelSize: Int, quality: Float) -> Data? {
        guard maximumPixelSize > 0 else { return nil }
        let options: CFDictionary = [
            kCGImageDestinationImageMaxPixelSize: maximumPixelSize as NSNumber,
            kCGImageSourceCreateThumbnailWithTransform: true as NSNumber,
            kCGImageDestinationLossyCompressionQuality: quality as NSNumber,
        ] as CFDictionary
        return imageData(nativeImage, typeIdentifier: "public.jpeg", options: options)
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
        guard let pixels, let space = pixels.colorSpace.cgColorSpace, space.model == .rgb else { return nil }
        return Self.makeImage(width, height, pixels.premultipliedRGBA, space, .premultipliedLast)
    }

    static func straightRGBA(width: Int, height: Int, bytes: Data) -> CGImage? {
        makeImage(width, height, bytes, CGColorSpaceCreateDeviceRGB(), .last)
    }

    private static func makeImage(_ width: Int, _ height: Int, _ bytes: Data, _ space: CGColorSpace, _ alpha: CGImageAlphaInfo) -> CGImage? {
        let row = width.multipliedReportingOverflow(by: 4), count = row.partialValue.multipliedReportingOverflow(by: height)
        guard width > 0, height > 0, !row.overflow, !count.overflow, count.partialValue == bytes.count,
              let provider = CGDataProvider(data: bytes as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: row.partialValue, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: alpha.rawValue), provider: provider,
                       decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}

extension NSImage: @retroactive PlatformBitmapSnapshotSource {
    public var frozenBitmap: PlatformBitmapSnapshot? {
        guard size.width > 0, size.height > 0,
              let bitmap = cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        return PlatformBitmapSnapshot(image: PlatformImage(bitmap, scale: CGFloat(bitmap.width) / size.width),
                                      size: size, bytesPerRow: bitmap.bytesPerRow)
    }
}

public extension PlatformBitmapSnapshot {
    func install(in host: CALayer) {
        Platform.current.compositor.batch(animated: false) {
            host.sublayers?.forEach { $0.removeFromSuperlayer() }
            let tile = CALayer()
            tile.anchorPoint = .zero
            tile.contentsGravity = .topLeft
            tile.frame = CGRect(origin: .zero, size: size)
            tile.contentsScale = image.scale
            tile.contents = image.cgImage
            host.addSublayer(tile)
        }
    }
}
