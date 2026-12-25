import Accelerate
import AppKit
import ImageIO
@_exported import MacPixels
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
        if let result = photoJPEG(nativeImage as! CGImage, quality: quality) { return result }
        return imageData(nativeImage, typeIdentifier: "public.jpeg", options: [kCGImageDestinationLossyCompressionQuality: quality as NSNumber] as CFDictionary)
    }

    private func photoJPEG(_ image: CGImage, quality: Float) -> Data? {
        let width = image.width, height = image.height, row = width * 4, bounds = CGRect(x: 0, y: 0, width: width, height: height)
        let info = CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard PlatformPhotoJPEG.fits(width: width, height: height),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: row, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info) else { return nil }
        context.setFillColor(NSColor.white.cgColor)
        context.fill(bounds)
        context.draw(image, in: bounds)
        return PlatformPhotoJPEG.encode(width: width, height: height, quality: quality, layout: .bgrx) { lines in
            context.data.map { [UInt8](Data(bytes: $0 + lines.lowerBound * row, count: lines.count * row)) } ?? []
        }
    }

    func jpegData(_ nativeImage: AnyObject, quality: Float, preservingColorProfile: Bool) -> Data? {
        guard preservingColorProfile else { return jpegData(nativeImage, quality: quality) }
        return imageData(nativeImage, typeIdentifier: "public.jpeg", options: [kCGImageDestinationLossyCompressionQuality: quality as NSNumber] as CFDictionary)
    }

    func nativeImage(_ image: PlatformImage) -> AnyObject? { image.cgImage }

    func jpegData(_ nativeImage: AnyObject, quality: Double, maximumPixelSize: Int?) -> Data? {
        guard (maximumPixelSize ?? 1) > 0, quality.isFinite, (0...1).contains(quality) else { return nil }
        var options: [CFString: NSNumber] = [kCGImageDestinationLossyCompressionQuality: quality as NSNumber]
        if let maximumPixelSize { options[kCGImageDestinationImageMaxPixelSize] = maximumPixelSize as NSNumber }
        return imageData(nativeImage, typeIdentifier: "public.jpeg", options: options as CFDictionary)
    }
}

public extension PlatformImage {
    init(_ image: NSImage) {
        guard let native = image.cgImage(forProposedRect: nil, context: nil, hints: nil), image.size.width > 0 else { self = .empty; return }
        self.init(native, scale: CGFloat(native.width) / image.size.width)
    }

    internal var nsImageAtPixelSize: NSImage? { cgImage.map { NSImage(cgImage: $0, size: CGSize(width: $0.width, height: $0.height)) } }

    init?(bitmapData data: Data) {
        guard let bitmap = NSBitmapImageRep(data: data), let native = bitmap.cgImage, bitmap.size.width > 0 else { return nil }
        self.init(native, scale: CGFloat(native.width) / bitmap.size.width)
    }

    static func straightRGBA(width: Int, height: Int, bytes: Data) -> CGImage? {
        let row = width.multipliedReportingOverflow(by: 4), count = row.partialValue.multipliedReportingOverflow(by: height)
        guard width > 0, height > 0, !row.overflow, !count.overflow, count.partialValue == bytes.count,
              let provider = CGDataProvider(data: bytes as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: row.partialValue, space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    var nsImage: NSImage { cgImage.map { NSImage(cgImage: $0, size: size) } ?? NSImage(size: size) }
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
