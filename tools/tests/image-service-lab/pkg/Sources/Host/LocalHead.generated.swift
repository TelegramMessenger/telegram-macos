import AppKit
import Accelerate
import ImageIO
import SwiftSignalKit

private enum System { static var backingScale: CGFloat = 1 }
public let deviceColorSpace: CGColorSpace = {
    return CGColorSpaceCreateDeviceRGB()

}()

private final class DisplayColorConversion {
    let colorSpace: CGColorSpace
    let converter: vImageConverter
    init(colorSpace: CGColorSpace, converter: vImageConverter) {
        self.colorSpace = colorSpace
        self.converter = converter
    }
}

private let displayColorConversion: Atomic<DisplayColorConversion?> = Atomic(value: nil)

public func setDisplayColorSpace(_ colorSpace: CGColorSpace?) {
    let settings = DeviceGraphicsContextSettings.shared
    guard let colorSpace = colorSpace, colorSpace.model == .rgb, !CFEqual(colorSpace, settings.colorSpace) else {
        _ = displayColorConversion.swap(nil)
        return
    }
    if let current = displayColorConversion.with({ $0 }), CFEqual(current.colorSpace, colorSpace) {
        return
    }
    var sourceFormat = vImage_CGImageFormat(bitsPerComponent: UInt32(settings.bitsPerComponent), bitsPerPixel: UInt32(settings.bitsPerPixel), colorSpace: Unmanaged.passUnretained(settings.colorSpace), bitmapInfo: settings.opaqueBitmapInfo, version: 0, decode: nil, renderingIntent: .defaultIntent)
    var destinationFormat = vImage_CGImageFormat(bitsPerComponent: UInt32(settings.bitsPerComponent), bitsPerPixel: UInt32(settings.bitsPerPixel), colorSpace: Unmanaged.passUnretained(colorSpace), bitmapInfo: settings.opaqueBitmapInfo, version: 0, decode: nil, renderingIntent: .defaultIntent)
    var error = vImage_Error(kvImageNoError)
    if let converter = vImageConverter_CreateWithCGImageFormat(&sourceFormat, &destinationFormat, nil, vImage_Flags(kvImageNoFlags), &error)?.takeRetainedValue(), error == kvImageNoError {
        _ = displayColorConversion.swap(DisplayColorConversion(colorSpace: colorSpace, converter: converter))
    } else {
        _ = displayColorConversion.swap(nil)
    }
}

public func convertPixelsToDisplayColorSpace(source: UnsafeRawPointer, destination: UnsafeMutableRawPointer, width: Int, height: Int, bytesPerRow: Int) -> CGColorSpace? {
    guard width > 0, height > 0, let conversion = displayColorConversion.with({ $0 }) else {
        return nil
    }
    var sourceBuffer = vImage_Buffer(data: UnsafeMutableRawPointer(mutating: source), height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: bytesPerRow)
    var destinationBuffer = vImage_Buffer(data: destination, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: bytesPerRow)
    if source == UnsafeRawPointer(destination) {
        guard vImageConverter_MustOperateOutOfPlace(conversion.converter, &sourceBuffer, &destinationBuffer, vImage_Flags(kvImageNoFlags)) == kvImageNoError else {
            return nil
        }
    }
    let flags = width * height > 256 * 256 ? vImage_Flags(kvImageNoFlags) : vImage_Flags(kvImageDoNotTile)
    guard vImageConvert_AnyToAny(conversion.converter, &sourceBuffer, &destinationBuffer, nil, flags) == kvImageNoError else {
        return nil
    }
    return conversion.colorSpace
}

public func makeDisplayImage(_ image: CGImage) -> CGImage {
    let settings = DeviceGraphicsContextSettings.shared
    guard displayColorConversion.with({ $0 }) != nil, let colorSpace = image.colorSpace, CFEqual(colorSpace, settings.colorSpace), image.bitsPerComponent == settings.bitsPerComponent, image.bitsPerPixel == settings.bitsPerPixel, image.bitmapInfo == settings.opaqueBitmapInfo, image.decode == nil else {
        return image
    }
    let length = image.bytesPerRow * image.height
    guard let data = image.dataProvider?.data, CFDataGetLength(data) >= length, let destination = malloc(length) else {
        return image
    }
    let converted: CGColorSpace? = withExtendedLifetime(data) {
        guard let source = CFDataGetBytePtr(data) else {
            return nil
        }
        return convertPixelsToDisplayColorSpace(source: source, destination: destination, width: image.width, height: image.height, bytesPerRow: image.bytesPerRow)
    }
    guard let displayColorSpace = converted else {
        free(destination)
        return image
    }
    guard let provider = CGDataProvider(dataInfo: nil, data: destination, size: length, releaseData: { _, data, _ in
        free(UnsafeMutableRawPointer(mutating: data))
    }) else {
        free(destination)
        return image
    }
    return CGImage(width: image.width, height: image.height, bitsPerComponent: image.bitsPerComponent, bitsPerPixel: image.bitsPerPixel, bytesPerRow: image.bytesPerRow, space: displayColorSpace, bitmapInfo: image.bitmapInfo, provider: provider, decode: nil, shouldInterpolate: image.shouldInterpolate, intent: image.renderingIntent) ?? image
}

public func getSharedDevideGraphicsContextSettings(context: CGContext?) -> DeviceGraphicsContextSettings {
    struct OpaqueSettings {
        let rowAlignment: Int
        let bitsPerPixel: Int
        let bitsPerComponent: Int
        let opaqueBitmapInfo: CGBitmapInfo
        let colorSpace: CGColorSpace

        public init(context: CGContext?) {

            let bitmapInfo = CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)
            self.rowAlignment =  context?.bytesPerRow ?? 32
            self.bitsPerPixel = context?.bitsPerPixel ?? 32
            self.bitsPerComponent = context?.bitsPerComponent ?? 8
            self.opaqueBitmapInfo = context?.bitmapInfo ?? bitmapInfo
            self.colorSpace = context?.colorSpace ?? deviceColorSpace

        }
    }

    let opaqueSettings: OpaqueSettings = .init(context: context)

    return DeviceGraphicsContextSettings(
        rowAlignment: opaqueSettings.rowAlignment,
        bitsPerPixel: opaqueSettings.bitsPerPixel,
        bitsPerComponent: opaqueSettings.bitsPerComponent,
        opaqueBitmapInfo: opaqueSettings.opaqueBitmapInfo,
        colorSpace: opaqueSettings.colorSpace
    )
}

public struct DeviceGraphicsContextSettings : Equatable {
    private static let installed: Atomic<DeviceGraphicsContextSettings?> = Atomic(value: nil)

    public static func install(_ context: CGContext?) {
        if let context = context {
            let size = NSMakeSize(CGFloat(1), CGFloat(1))

            let baseValue = context.bitsPerPixel * Int(size.width) / 8
            let bytesPerRow = (baseValue + 31) & ~0x1F
            let length = bytesPerRow * 2
            let bytes = malloc(length)!

            if context.colorSpace?.model != .rgb {
                _ = installed.swap(getSharedDevideGraphicsContextSettings(context: nil))
            } else {
                let ctx = CGContext(
                     data: bytes,
                     width: context.width,
                     height: context.height,
                     bitsPerComponent: context.bitsPerComponent,
                     bytesPerRow: bytesPerRow,
                     space: context.colorSpace ?? deviceColorSpace,
                     bitmapInfo: context.bitmapInfo.rawValue,
                     releaseCallback: nil,
                     releaseInfo: nil
                 )
                _ = installed.swap(getSharedDevideGraphicsContextSettings(context: ctx))
            }
        } else {
            _ = installed.swap(getSharedDevideGraphicsContextSettings(context: nil))
        }
    }

    public static var shared: DeviceGraphicsContextSettings {
        if let installed = installed.with ({ $0 }) {
            return installed
        } else {
            return getSharedDevideGraphicsContextSettings(context: nil)
        }
    }

    public let rowAlignment: Int
    public let bitsPerPixel: Int
    public let bitsPerComponent: Int
    public let opaqueBitmapInfo: CGBitmapInfo
    public let colorSpace: CGColorSpace

    public func bytesPerRow(forWidth width: Int) -> Int {
        let baseValue = self.bitsPerPixel * width / 8
        return (baseValue + 31) & ~0x1F
    }
}

public class DrawingContext {
    public let size: CGSize
    public let scale: CGFloat
    public let scaledSize: CGSize
    public let bytesPerRow: Int
    private let bitmapInfo: CGBitmapInfo
    public let length: Int

    public let bytes: UnsafeMutableRawPointer
    let provider: CGDataProvider?

    private let context: CGContext
    public private(set) var isHighQuality: Bool = true

    public func withContext(isHighQuality: Bool = true, _ f: (CGContext) -> ()) {

        self.isHighQuality = isHighQuality

        f(self.context)
    }

    deinit {
    }

    public func withFlippedContext(isHighQuality: Bool = true, horizontal: Bool = false, vertical: Bool = false, _ f: (CGContext) -> ()) {
        self.isHighQuality = isHighQuality

        let _context = self.context

        _context.translateBy(x: self.size.width / 2.0, y: self.size.height / 2.0)
        _context.scaleBy(x: horizontal ? -1.0 : 1.0, y: vertical ? -1.0 : 1.0)
        _context.translateBy(x: -self.size.width / 2.0, y: -self.size.height / 2.0)

        f(_context)

        _context.translateBy(x: self.size.width / 2.0, y: self.size.height / 2.0)
        _context.scaleBy(x: horizontal ? -1.0 : 1.0, y: vertical ? -1.0 : 1.0)
        _context.translateBy(x: -self.size.width / 2.0, y: -self.size.height / 2.0)
    }

    public init(size: CGSize, scale: CGFloat, clear: Bool = false) {
        let size = NSMakeSize(max(size.width, 1), max(size.height, 1))
        self.size = size

        let actualScale: CGFloat
        if scale.isZero {
            actualScale = System.backingScale
        } else {
            actualScale = scale
        }

        self.scale = scale
        self.scaledSize = CGSize(width: size.width * actualScale, height: size.height * actualScale)

        let settings = DeviceGraphicsContextSettings.shared
        self.bytesPerRow = settings.bytesPerRow(forWidth: Int(scaledSize.width))
        self.length = self.bytesPerRow * Int(scaledSize.height)

        self.bitmapInfo = settings.opaqueBitmapInfo

        self.bytes = malloc(length)!

        let ctx = CGContext(
            data: self.bytes,
             width: Int(self.scaledSize.width),
             height: Int(self.scaledSize.height),
             bitsPerComponent: settings.bitsPerComponent,
             bytesPerRow: self.bytesPerRow,
             space: settings.colorSpace,
             bitmapInfo: self.bitmapInfo.rawValue,
             releaseCallback: nil,
             releaseInfo: nil
         )

        self.context = ctx!

        self.context.scaleBy(x: actualScale, y: actualScale)

        if clear {
            memset(self.bytes, 0, self.length)
        }
        self.provider = CGDataProvider(dataInfo: bytes, data: bytes, size: length, releaseData: { bytes, _, _ in
            free(bytes)
        })
    }

    public func generateDisplayImage() -> CGImage? {
        if let provider = self.provider, let displayColorSpace = convertPixelsToDisplayColorSpace(source: self.bytes, destination: self.bytes, width: Int(scaledSize.width), height: Int(scaledSize.height), bytesPerRow: self.bytesPerRow) {
            return CGImage(width: Int(scaledSize.width), height: Int(scaledSize.height), bitsPerComponent: self.context.bitsPerComponent, bitsPerPixel: self.context.bitsPerPixel, bytesPerRow: self.context.bytesPerRow, space: displayColorSpace, bitmapInfo: self.context.bitmapInfo, provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        }
        return self.generateImage()
    }

    public func generateImage() -> CGImage? {
        if let image = CGImage(width: Int(scaledSize.width),
                               height: Int(scaledSize.height),
                               bitsPerComponent: self.context.bitsPerComponent,
                               bitsPerPixel: self.context.bitsPerPixel,
                               bytesPerRow: self.context.bytesPerRow,
                               space: self.context.colorSpace!,
                               bitmapInfo: self.context.bitmapInfo,
                               provider: provider!,
                               decode: nil,
                               shouldInterpolate: true,
                               intent: .defaultIntent) {
            return image
        } else {
            return nil
        }
    }

}
public enum ParsingError: Error {
    case Generic
}

public func readCGFloat(_ index: inout UnsafePointer<UInt8>, end: UnsafePointer<UInt8>, separator: UInt8) throws -> CGFloat {
    let begin = index
    var seenPoint = false
    while index <= end {
        let c = index.pointee
        index = index.successor()

        if c == 46 {
            if seenPoint {
                throw ParsingError.Generic
            } else {
                seenPoint = true
            }
        } else if c == separator {
            break
        } else if !((c >= 48 && c <= 57) || c == 45 || c == 101 || c == 69) {
            throw ParsingError.Generic
        }
    }

    if index == begin {
        throw ParsingError.Generic
    }

    if let value = NSString(bytes: UnsafeRawPointer(begin), length: index - begin, encoding: String.Encoding.utf8.rawValue)?.floatValue {
        return CGFloat(value)
    } else {
        throw ParsingError.Generic
    }
}
public func convertSvgPath(_ path: StaticString) throws -> CGPath {
    var index: UnsafePointer<UInt8> = path.utf8Start
    let end = path.utf8Start.advanced(by: path.utf8CodeUnitCount)
    var currentPoint = CGPoint()

    let result = CGMutablePath()

    while index < end {
        let c = index.pointee
        index = index.successor()

        if c == 77 {
            let x = try readCGFloat(&index, end: end, separator: 44)
            let y = try readCGFloat(&index, end: end, separator: 32)

            currentPoint = CGPoint(x: x, y: y)
            result.move(to: currentPoint)
        } else if c == 76 {
            let x = try readCGFloat(&index, end: end, separator: 44)
            let y = try readCGFloat(&index, end: end, separator: 32)

            currentPoint = CGPoint(x: x, y: y)
            result.addLine(to: currentPoint)
        } else if c == 72 {
            let x = try readCGFloat(&index, end: end, separator: 32)

            currentPoint = CGPoint(x: x, y: currentPoint.y)
            result.addLine(to: currentPoint)
        } else if c == 86 {
            let y = try readCGFloat(&index, end: end, separator: 32)

            currentPoint = CGPoint(x: currentPoint.x, y: y)
            result.addLine(to: currentPoint)
        } else if c == 67 {
            let x1 = try readCGFloat(&index, end: end, separator: 44)
            let y1 = try readCGFloat(&index, end: end, separator: 32)
            let x2 = try readCGFloat(&index, end: end, separator: 44)
            let y2 = try readCGFloat(&index, end: end, separator: 32)
            let x = try readCGFloat(&index, end: end, separator: 44)
            let y = try readCGFloat(&index, end: end, separator: 32)

            currentPoint = CGPoint(x: x, y: y)
            result.addCurve(to: currentPoint, control1: CGPoint(x: x1, y: y1), control2: CGPoint(x: x2, y: y2))
        } else if c == 90 {
            if index != end && index.pointee != 32 {
                throw ParsingError.Generic
            }
        } else if c == 83 {
            if index != end && index.pointee != 32 {
                throw ParsingError.Generic
            }
        } else if c == 32 {
            continue
        } else {
            throw ParsingError.Generic
        }
    }

    return result
}
public func addAvatarBubblePath(context: CGContext, rect: CGRect) {
    if let path = try? convertSvgPath("M60,30.274903 C60,46.843446 46.568544,60.274904 30,60.274904 C13.431458,60.274904 0,46.843446 0,30.274903 C0,23.634797 2.158635,17.499547 5.810547,12.529785 L6.036133,12.226074 C6.921364,10.896042 7.367402,8.104698 5.548828,5.316895 C3.606939,2.340088 1.186019,0.979668 2.399414,0.470215 C3.148032,0.156204 7.572027,0.000065 10.764648,1.790527 C12.148517,2.56662 13.2296,3.342422 14.09224,4.039734 C14.42622,4.309704 14.892063,4.349773 15.265962,4.138523 C19.618079,1.679604 24.644722,0.274902 30,0.274902 C46.568544,0.274902 60,13.70636 60,30.274903 Z ") {
        let sx = rect.width / 60.0
        let sy = rect.height / 60.0
        var transform = CGAffineTransform(
            a: sx, b: 0.0,
            c: 0.0, d: -sy,
            tx: rect.minX,
            ty: rect.minY + rect.height
        )
        let transformedPath = path.copy(using: &transform)!
        context.addPath(transformedPath)
    }
}

public func roundImage(_ data:Data, _ s:NSSize, cornerRadius:CGFloat = -1, reversed:Bool = false, scale:CGFloat = 1.0, bubble: Bool = false) -> CGImage? {
    return autoreleasepool {
        let image:CGImageSource? = CGImageSourceCreateWithData(data as CFData, nil)

        let size = NSMakeSize(s.width * scale, s.height * scale)

        let context = DrawingContext(size: size, scale: 1)

        context.withContext { ctx in
            ctx.clear(size.bounds)
            if let img = image {

                let thumbOptions: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceThumbnailMaxPixelSize: max(size.width, size.height),
                    kCGImageSourceShouldCache: false
                ]
                let cimage = CGImageSourceCreateThumbnailAtIndex(img, 0, thumbOptions as CFDictionary)
                if let c = cimage {

                    if bubble {
                        let rect = CGRect(origin: CGPoint(), size: size)
                        ctx.translateBy(x: rect.midX, y: rect.midY)
                        ctx.scaleBy(x: 1.0, y: -1.0)
                        ctx.translateBy(x: -rect.midX, y: -rect.midY)
                        addAvatarBubblePath(context: ctx, rect: rect)
                        ctx.translateBy(x: rect.midX, y: rect.midY)
                        ctx.scaleBy(x: 1.0, y: -1.0)
                        ctx.translateBy(x: -rect.midX, y: -rect.midY)
                        ctx.clip()
                    } else {
                        if cornerRadius == -1 {
                            var startAngle: Float = Float(2 * Double.pi)
                            var endAngle: Float = 0.0
                            let radius:Float = Float(size.width/2.0)
                            let center = NSMakePoint(size.width/2.0, size.height/2.0)

                            startAngle = startAngle - Float(Double.pi / 2)
                            endAngle = endAngle - Float(Double.pi / 2)
                            ctx.addArc(center: center, radius: CGFloat(radius), startAngle: CGFloat(startAngle), endAngle: CGFloat(endAngle), clockwise: false)
                        } else if cornerRadius > 0 {
                            var cornerRadius = cornerRadius * System.backingScale
                            let minx:CGFloat = 0, midx = size.width/2.0, maxx = size.width
                            let miny:CGFloat = 0, midy = size.height/2.0, maxy = size.height

                            if size.width < 40, cornerRadius / 2 == size.width / 3 {
                                cornerRadius = size.width / 3
                            }

                            ctx.move(to: NSMakePoint(minx, midy))
                            ctx.addArc(tangent1End: NSMakePoint(minx, miny), tangent2End: NSMakePoint(midx, miny), radius: cornerRadius)
                            ctx.addArc(tangent1End: NSMakePoint(maxx, miny), tangent2End: NSMakePoint(maxx, midy), radius: cornerRadius)
                            ctx.addArc(tangent1End: NSMakePoint(maxx, maxy), tangent2End: NSMakePoint(midx, maxy), radius: cornerRadius)
                            ctx.addArc(tangent1End: NSMakePoint(minx, maxy), tangent2End: NSMakePoint(minx, midy), radius: cornerRadius)
                        }

                        if cornerRadius > 0 || cornerRadius == -1 {
                            ctx.closePath()
                            ctx.clip()
                        }
                    }

                    if reversed {
                        ctx.translateBy(x: size.width/2.0, y: size.height/2.0)
                        ctx.scaleBy(x: 1.0, y: -1.0)
                        ctx.translateBy(x: -(size.width/2.0), y: -(size.height/2.0))

                    }

                    ctx.interpolationQuality = .low
                    if s.width != s.height {
                        ctx.draw(c, in: size.bounds.focus(size.aspectFilled(c.systemSize.aspectFitted(size))))
                    } else {
                        ctx.draw(c, in: size.bounds)
                    }
                }
            }
        }
        return context.generateImage()
    }
}

extension CGSize {
    func aspectFilled(_ size: CGSize) -> CGSize {
        let scale = max(size.width / max(1.0, self.width), size.height / max(1.0, self.height))
        return CGSize(width: ceil(self.width * scale), height: ceil(self.height * scale))
    }
    func aspectFitted(_ size: CGSize) -> CGSize {
        let scale = min(size.width / max(1.0, self.width), size.height / max(1.0, self.height))
        return CGSize(width: floor(self.width * scale), height: floor(self.height * scale))
    }
    var bounds: CGRect {
        return NSMakeRect(0, 0, width, height)
    }
}
extension CGRect {
    func focus(_ size:NSSize) -> NSRect {
        var x:CGFloat = 0
        var y:CGFloat = 0

        x = CGFloat(round((self.width - size.width)/2.0))
        y = CGFloat(round((self.height - size.height)/2.0))

        return NSMakeRect(x, y, size.width, size.height)
    }
}
extension CGImage {
    var systemSize:NSSize {
        return NSMakeSize(CGFloat(width) / scale, CGFloat(height) / scale)
    }
    var scale:CGFloat {
        return System.backingScale
    }
}

enum LocalHeadReference {
    static let revision = "30547037db95d5b069d75793957cd1807e11a0c6"
    private static let thumbnailWorkers = ThreadPool(threadCount: 2, threadPriority: 0.3)
    private static let avatarWorkers = ThreadPool(threadCount: 5, threadPriority: 1)
    private static var screenProfile: CGColorSpace?

    static func configure(screenColorSpace: CGColorSpace?, backingScale: CGFloat) {
        precondition(Thread.isMainThread)
        System.backingScale = backingScale
        screenProfile = screenColorSpace
        setDisplayColorSpace(screenColorSpace)
        let name = screenColorSpace?.name as String? ?? "unavailable"
        print("LOCALHEADCONFIG displayProfileAvailable=\(screenColorSpace == nil ? "no" : "yes") displayColorSpace=\(name) conversionConfigured=\(displayColorConversion.with { $0 != nil } ? "yes" : "no")")
    }

    static func decodeThumbnail(_ action: @escaping () -> Void) {
        thumbnailWorkers.nextQueue().addTask(ThreadPoolTask { _ in action() })
    }

    static func decodeAvatar(_ action: @escaping () -> Void) {
        avatarWorkers.nextQueue().addTask(ThreadPoolTask { _ in action() })
    }

    static func thumbnail(data: Data, width: Int, height: Int) -> CGImage? {
        precondition(width > 0 && height > 0)
        let size = CGSize(width: width, height: height)
        let context = DrawingContext(size: size, scale: 1, clear: true)
        let fittedSize = size
        let fittedRect = CGRect(origin: .zero, size: fittedSize)
        let fullSizeData = data
        var fullSizeImage: CGImage?
                    let options = NSMutableDictionary()
                    options.setValue(max(fittedSize.width * context.scale, fittedSize.height * context.scale) as NSNumber, forKey: kCGImageSourceThumbnailMaxPixelSize as String)
                    options.setValue(false as NSNumber, forKey: kCGImageSourceShouldCache as String)

                       options.setValue(true as NSNumber, forKey: kCGImageSourceCreateThumbnailFromImageAlways as String)
                    if let imageSource = CGImageSourceCreateWithData(fullSizeData as CFData, nil), let image = CGImageSourceCreateThumbnailAtIndex(imageSource, 0, options as CFDictionary) {
                        fullSizeImage = image

        }
        guard let fullSizeImage else { return nil }
        context.withContext { c in
            c.setBlendMode(.copy)
            c.interpolationQuality = .low
            c.draw(fullSizeImage, in: fittedRect)
        }
        return context.generateDisplayImage()
    }

    static func avatar(data: Data, side: Int) -> CGImage? {
        precondition(side > 0)
        return roundImage(data, CGSize(width: side, height: side), scale: 1).map(makeDisplayImage)
    }

    static func expectedColorSpace() -> CGColorSpace {
        displayColorConversion.with { $0?.colorSpace } ?? DeviceGraphicsContextSettings.shared.colorSpace
    }

    static func expectedBytesPerRow(width: Int) -> Int {
        DeviceGraphicsContextSettings.shared.bytesPerRow(forWidth: width)
    }

    static func expectedBitmapInfo() -> CGBitmapInfo {
        DeviceGraphicsContextSettings.shared.opaqueBitmapInfo
    }

    static func validateOutput(_ image: CGImage, avatar: Bool, report: Bool) {
        let settings = DeviceGraphicsContextSettings.shared
        let target = expectedColorSpace()
        guard let actual = image.colorSpace else { preconditionFailure("local-head output has no color space") }
        let configuredConversion = displayColorConversion.with { $0 != nil }
        let converted = configuredConversion && CFEqual(actual, target)
        precondition(converted || CFEqual(actual, settings.colorSpace), "local-head output uses neither the HEAD source nor display profile")
        precondition(image.bitsPerComponent == settings.bitsPerComponent && image.bitsPerPixel == settings.bitsPerPixel)
        precondition(image.bitmapInfo == settings.opaqueBitmapInfo)
        precondition(image.bytesPerRow == settings.bytesPerRow(forWidth: image.width))
        precondition(image.shouldInterpolate)
        if report {
            let original = settings.colorSpace.name as String? ?? "unnamed"
            let final = actual.name as String? ?? "unnamed"
            let display = screenProfile?.name as String? ?? "unavailable"
            let matchesDisplay = screenProfile.map { CFEqual(actual, $0) ? "yes" : "no" } ?? "unavailable"
            let conversion = converted ? (avatar ? "vImage-copy" : "vImage-in-place") : "none"
            print("IMAGEFORMAT local-head kind=\(avatar ? "avatar" : "thumbnail") preconversionColorSpace=\(original) colorSpace=\(final) displayColorSpace=\(display) matchesDisplay=\(matchesDisplay) bitsPerComponent=\(image.bitsPerComponent) bitsPerPixel=\(image.bitsPerPixel) bitmapInfo=\(image.bitmapInfo.rawValue) width=\(image.width) height=\(image.height) rowBytes=\(image.bytesPerRow) rowAlignment=32 conversion=\(conversion) caCommit=implicit")
        }
    }
}
